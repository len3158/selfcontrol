//
//  SCAppXPC.m
//  SelfControl
//
//  Created by Charlie Stigler on 7/4/20.
//

#import "SCXPCClient.h"
#import "SCDaemonProtocol.h"
#import <ServiceManagement/ServiceManagement.h>
#import "SCXPCAuthorization.h"
#import "SCErr.h"
#import "SCBlockUtilities.h"

@interface SCXPCClient () {
    AuthorizationRef    _authRef;
}

@property (atomic, strong, readwrite) NSXPCConnection* daemonConnection;
@property (atomic, copy, readwrite) NSData* authorization;

- (void)registerDaemonService:(void(^)(NSError*))callback attemptsLeft:(int)attemptsLeft;
@end

@implementation SCXPCClient

- (void)setupAuthorization {
    // this is mostly copied from Apple's Even Better Authorization Sample

    // Create our connection to the authorization system.
    //
    // If we can't create an authorization reference then the app is not going to be able
    // to do anything requiring authorization.  Generally this only happens when you launch
    // the app in some wacky, and typically unsupported, way.
    
    // if we've already got an authorization session, no need to make another
    if (self.authorization) {
        return;
    }
    
    AuthorizationRef authRef;
    OSStatus errCode = AuthorizationCreate(NULL, kAuthorizationEmptyEnvironment, 0, &authRef);
    if (errCode) {
        NSError* err = [NSError errorWithDomain: NSOSStatusErrorDomain code: errCode userInfo: nil];
        NSLog(@"Failed to set up initial authorization with error %@", err);
        [SCSentry captureError: err];
    } else {
        [self updateStoredAuthorization: authRef];
    }
}

- (void)updateStoredAuthorization:(AuthorizationRef)authRef {
    self->_authRef = authRef;
    if (!self->_authRef) {
        self.authorization = nil;
        return;
    }
    
    AuthorizationExternalForm extForm;
    OSStatus errCode = AuthorizationMakeExternalForm(self->_authRef, &extForm);
    if (errCode) {
        NSError* err = [NSError errorWithDomain: NSOSStatusErrorDomain code: errCode userInfo: nil];
        NSLog(@"Failed to update stored authorization with error %@", err);
        [SCSentry captureError: err];
    } else {
        self.authorization = [[NSData alloc] initWithBytes: &extForm length: sizeof(extForm)];
    }

    // If we successfully connected to Authorization Services, add definitions for our default
    // rights (unless they're already in the database).
    [SCXPCAuthorization setupAuthorizationRights: self->_authRef];
}

// Ensures that we're connected to our helper tool
// should only be called from the main thread
// Copied from Apple's EvenBetterAuthorizationSample
- (void)connectToHelperTool {
    assert([NSThread isMainThread]);
    NSLog(@"Connecting to helper tool, daemon connection is %@", self.daemonConnection);
    
    [self setupAuthorization];
    
    if (self.daemonConnection == nil) {
        self.daemonConnection = [[NSXPCConnection alloc] initWithMachServiceName: SC_DAEMON_MACH_SERVICE options: NSXPCConnectionPrivileged];
        self.daemonConnection.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(SCDaemonProtocol)];
        // only talk to our own daemon
        [self.daemonConnection setCodeSigningRequirement: [SCMiscUtilities codeSigningRequirementForIdentifiers: @[SC_DAEMON_BUNDLE_ID]]];
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-retain-cycles"
        // We can ignore the retain cycle warning because a) the retain taken by the
        // invalidation handler block is released by us setting it to nil when the block
        // actually runs, and b) the retain taken by the block passed to -addOperationWithBlock:
        // will be released when that operation completes and the operation itself is deallocated
        // (notably self does not have a reference to the NSBlockOperation).
        // note we need a local reference to the daemonConnection since there is a race condition where
        // we could reinstantiate a new connection before the handler fires, and we don't want to clear the new connection
        NSXPCConnection* connection = self.daemonConnection;
        connection.invalidationHandler = ^{
            // If the connection gets invalidated then, on the main thread, nil out our
            // reference to it.  This ensures that we attempt to rebuild it the next time around.
            connection.invalidationHandler = connection.interruptionHandler = nil;
                        
            if (connection == self.daemonConnection) {
                // dispatch_sync on main thread would deadlock, so be careful
                if ([NSThread isMainThread]) {
                    self.daemonConnection = nil;
                } else {
                    // running this synchronously ensures that the daemonConnection is nil'd out even if
                    // reinstantiate the connection immediately
                    NSLog(@"About to dispatch_sync");
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        self.daemonConnection = nil;
                    });
                }
                NSLog(@"CONNECTION INVALIDATED");
            }
        };
        // our interruption handler is just our invalidation handler, except we retry afterward
        connection.interruptionHandler = ^{
            NSLog(@"Helper tool connection interrupted");
            if (connection.invalidationHandler != nil) {
                connection.invalidationHandler();
            }

            // interruptions may have happened because the daemon crashed
            // so wait a second and try to reconnect
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                NSLog(@"Retrying helper tool connection!");
                [self connectToHelperTool];
            });
        };

        #pragma clang diagnostic pop
        [self.daemonConnection resume];
                
        NSLog(@"Started helper connection!");
    }
}

// Acquire the startBlock right up front so the user is prompted (password or
// Touch ID) once, before we talk to the daemon.
- (NSError*)acquireStartBlockRight {
    [self setupAuthorization];

    AuthorizationItem startBlockRight = { SC_AUTH_RIGHT_START_BLOCK, 0, NULL, 0 };
    AuthorizationRights authRights = { 1, &startBlockRight };
    AuthorizationFlags flags = kAuthorizationFlagDefaults | kAuthorizationFlagExtendRights | kAuthorizationFlagInteractionAllowed;

    OSStatus status = AuthorizationCopyRights(self->_authRef, &authRights, kAuthorizationEmptyEnvironment, flags, NULL);
    if (status == errAuthorizationSuccess) return nil;

    // if it's just the user cancelling, make that obvious to listeners so they can ignore it
    if (status == AUTH_CANCELLED_STATUS) return [SCErr errorWithCode: 1];

    NSLog(@"ERROR: Failed to authorize starting a block with status %d.", status);
    NSError* err = [SCErr errorWithCode: 501];
    [SCSentry captureError: err];
    return err;
}

- (SMAppService*)daemonService {
    return [SMAppService daemonServiceWithPlistName: SC_DAEMON_PLIST_NAME];
}

// Makes sure the helper daemon is registered with launchd via SMAppService AND answers.
// Unlike the old SMJobBless flow, this does NOT remove and reinstall the daemon on
// every block: once registered (and approved in Login Items) it stays registered,
// so users are no longer asked to "install a helper" each time.
//
// "Registered" isn't enough, though: launchd keeps a reference to the app bundle the
// daemon was registered from. When the app is replaced (an update, or a fresh copy in
// /Applications), that reference can go stale and launchd fails to start the daemon
// forever ("copy_bundle_path ... Invalid or missing Program"), while SMAppService still
// reports it as enabled. So when it's enabled we ask the daemon for its version, and
// re-register if it doesn't answer in time or is older than this app.
- (void)installDaemon:(void(^)(NSError*))callback {
    NSError* authErr = [self acquireStartBlockRight];
    if (authErr != nil) {
        callback(authErr);
        return;
    }

    SMAppService* service = [self daemonService];
    NSLog(@"Helper daemon status before registering: %ld", (long)service.status);

    if (service.status != SMAppServiceStatusEnabled) {
        [self registerDaemonService: callback];
        return;
    }

    // Ad-hoc builds (no DEVELOPMENT_TEAM): the registration is pinned to the exact
    // daemon binary that was registered, not to a team + identifier. After any rebuild
    // or update, launchd refuses the new binary at the next boot, even if the old daemon
    // is still running and answering now. So re-register on every install.
    // Never while a block is running: unregistering stops the daemon that enforces it.
    BOOL permanentBlockOn = [NSFileManager.defaultManager fileExistsAtPath: SC_PERMANENT_MARKER_PATH];
    if (SC_TEAM_ID.length == 0 && ![SCBlockUtilities anyBlockIsRunning] && !permanentBlockOn) {
        NSLog(@"Ad-hoc build: re-registering the helper daemon so it matches this build");
        [self unregisterThenRegister: service callback: callback];
        return;
    }

    [self checkDaemonResponds:^(BOOL responds) {
        if (responds) {
            callback(nil);
            return;
        }
        NSLog(@"Helper daemon is registered but not answering (or out of date); re-registering it");
        [SCSentry addBreadcrumb: @"Re-registering unresponsive daemon" category: @"xpc"];
        [self unregisterThenRegister: service callback: callback];
    }];
}

- (void)unregisterThenRegister:(SMAppService*)service callback:(void(^)(NSError*))callback {
    [service unregisterWithCompletionHandler:^(NSError * _Nullable unregisterErr) {
        if (unregisterErr != nil) {
            NSLog(@"WARNING: Unregistering helper daemon failed with error %@", unregisterErr);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self registerDaemonService: callback];
        });
    }];
}

// How long a registered daemon gets to answer before we consider its registration stale.
// launchd starts it on demand, which normally takes well under a second.
static const NSTimeInterval SCDaemonResponseTimeout = 8.0;

// Calls back exactly once, on the main queue: YES if the daemon answered with a version
// at least as new as ours within SCDaemonResponseTimeout.
- (void)checkDaemonResponds:(void(^)(BOOL responds))callback {
    __block BOOL done = NO;
    void (^finish)(BOOL) = ^(BOOL responds) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) return;
            done = YES;
            if (!responds) {
                // drop the connection that is stuck waiting on launchd
                [self.daemonConnection invalidate];
            }
            callback(responds);
        });
    };

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SCDaemonResponseTimeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!done) NSLog(@"Helper daemon did not answer within %.0f seconds", SCDaemonResponseTimeout);
        finish(NO);
    });

    [self getVersion:^(NSString* version, NSError* error) {
        if (error != nil || version == nil) {
            finish(NO);
            return;
        }
        BOOL upToDate = [version compare: SELFCONTROL_VERSION_STRING options: NSNumericSearch] != NSOrderedAscending;
        if (!upToDate) NSLog(@"Helper daemon version %@ is older than the app (%@)", version, SELFCONTROL_VERSION_STRING);
        finish(upToDate);
    }];
}

// openSystemSettingsLoginItems sometimes does nothing (seen on macOS 26/27 right after a
// restart), so also open the Login Items page by its URL.
+ (void)openLoginItemsSettings {
    [SMAppService openSystemSettingsLoginItems];
    NSTask* open = [NSTask new];
    open.launchPath = @"/usr/bin/open";
    open.arguments = @[@"x-apple.systempreferences:com.apple.LoginItems-Settings.extension"];
    @try { [open launch]; } @catch (NSException* e) { NSLog(@"Couldn't open Login Items: %@", e); }
}

// Polls until the user turns Heimdall on in Login Items, then finishes registering.
- (void)waitForApproval:(void(^)(NSError*))callback secondsLeft:(int)secondsLeft {
    SMAppServiceStatus status = [self daemonService].status;
    if (status == SMAppServiceStatusEnabled) {
        NSLog(@"Helper daemon approved in Login Items");
        [self registerDaemonService: callback attemptsLeft: 5];
        return;
    }
    if (status != SMAppServiceStatusRequiresApproval || secondsLeft <= 0) {
        callback([SCErr errorWithCode: 502]);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [self waitForApproval: callback secondsLeft: secondsLeft - 1];
    });
}

- (void)registerDaemonService:(void(^)(NSError*))callback {
    [self registerDaemonService: callback attemptsLeft: 5];
}

// Right after an unregister, macOS can still be tearing the old registration down and
// register fails with a transient internal error, so retry a few times with a short pause.
- (void)registerDaemonService:(void(^)(NSError*))callback attemptsLeft:(int)attemptsLeft {
    SMAppService* service = [self daemonService];
    NSError* registerErr = nil;
    BOOL registered = [service registerAndReturnError: &registerErr];

    if (!registered && service.status == SMAppServiceStatusNotRegistered && attemptsLeft > 1) {
        NSLog(@"Registering helper daemon failed with %@, retrying", registerErr);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [self registerDaemonService: callback attemptsLeft: attemptsLeft - 1];
        });
        return;
    }

    if (service.status == SMAppServiceStatusRequiresApproval) {
        // macOS needs the user to allow the background item once (and again after an update
        // of an ad-hoc signed build). Take them to the switch and carry on once it's on.
        NSLog(@"Helper daemon requires approval in Login Items");
        [SCXPCClient openLoginItemsSettings];
        [self waitForApproval: callback secondsLeft: 120];
        return;
    }

    if (!registered || service.status != SMAppServiceStatusEnabled) {
        NSLog(@"WARNING: Registering helper daemon failed (status %ld) with error %@", (long)service.status, registerErr);
        NSError* err = [SCErr errorWithCode: 500 subDescription: registerErr.localizedDescription ?: @"unknown error"];
        if (![SCMiscUtilities errorIsAuthCanceled: registerErr]) {
            [SCSentry captureError: err];
        }
        callback(err);
        return;
    }

    NSLog(@"Helper daemon registered successfully!");

    // Registered isn't the same as runnable: after a new build of an ad-hoc signed app is
    // installed, macOS keeps the previous build's launch constraint until a restart, and
    // launchd refuses to start the new daemon. Check it actually answers, and if it doesn't,
    // tell the user to restart instead of letting the block request time out.
    [self.daemonConnection invalidate];
    self.daemonConnection = nil;
    [self checkDaemonResponds:^(BOOL responds) {
        if (responds) {
            callback(nil);
        } else {
            NSLog(@"ERROR: Helper daemon was registered but launchd won't start it; a restart is needed");
            callback([SCErr errorWithCode: 503]);
        }
    }];
}

// Re-registers the daemon so launchd restarts it from the current app bundle
// (used when a running daemon reports an older version than the app).
- (void)reinstallDaemon:(void(^)(NSError*))callback {
    SMAppService* service = [self daemonService];
    [service unregisterWithCompletionHandler:^(NSError * _Nullable unregisterErr) {
        if (unregisterErr != nil) {
            NSLog(@"WARNING: Unregistering helper daemon failed with error %@", unregisterErr);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self installDaemon: callback];
        });
    }];
}

- (void)refreshConnectionAndRun:(void(^)(void))callback {
    // when we're refreshing the connection, we can end up in a slightly awkward situation:
    // if we call invalidate, but immediately start to reconnect before daemonConnection can be nil'd out
    // then we risk trying to use the invalidated connection
    // the fix? nil out daemonConnection before invalidating it in the refresh case
    
    if (self.daemonConnection == nil) {
        callback();
        return;
    }
    void (^standardInvalidationHandler)(void) = self.daemonConnection.invalidationHandler;
    
    // wait until the invalidation handler runs, then run our callback
    __weak typeof(self) weakSelf = self;
    self.daemonConnection.invalidationHandler = ^{
        __strong typeof(self) strongSelf = weakSelf;
        if (standardInvalidationHandler != nil) {
            standardInvalidationHandler();
        }
        strongSelf.daemonConnection = nil;
        callback();
    };
    
    [self.daemonConnection performSelectorOnMainThread: @selector(invalidate) withObject: nil waitUntilDone: YES];
}

// Also copied from Apple's EvenBetterAuthorizationSample
// Connects to the helper tool and then executes the supplied command block on the
// main thread, passing it an error indicating if the connection was successful.
- (void)connectAndExecuteCommandBlock:(void(^)(NSError *))commandBlock {
    // Ensure that there's a helper tool connection in place.
    
    [self performSelectorOnMainThread: @selector(connectToHelperTool) withObject:nil waitUntilDone: YES];

    // Run the command block.  Note that we never error in this case because, if there is
    // an error connecting to the helper tool, it will be delivered to the error handler
    // passed to -remoteObjectProxyWithErrorHandler:.  However, I maintain the possibility
    // of an error here to allow for future expansion.

    commandBlock(nil);
}

- (void)getVersion:(void(^)(NSString* version, NSError* error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) {
            NSLog(@"Failed to get daemon version with connection error: %@", connectError);
            [SCSentry captureError: connectError];
            reply(nil, connectError);
        } else {
            [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
                NSLog(@"Failed to get daemon version with remote object proxy error: %@", proxyError);
                [SCSentry captureError: proxyError];
                reply(nil, proxyError);
            }] getVersionWithReply:^(NSString * _Nonnull version) {
                reply(version, nil);
            }];
        }
    }];
}

- (void)updatePermanentBlock:(NSDictionary*)changes reply:(void(^)(NSError* _Nullable error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) { reply(connectError); return; }
        [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
            NSLog(@"Permanent block update failed with remote object proxy error: %@", proxyError);
            reply(proxyError);
        }] updatePermanentBlock: changes authorization: self.authorization reply:^(NSError* error) {
            if (error != nil && ![SCMiscUtilities errorIsAuthCanceled: error]) {
                NSLog(@"Permanent block update failed with error = %@", error);
            }
            reply(error);
        }];
    }];
}

- (void)permanentBlockStatus:(void(^)(NSDictionary* _Nullable status, NSError* _Nullable error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) { reply(nil, connectError); return; }
        [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
            reply(nil, proxyError);
        }] permanentBlockStatusWithReply:^(NSDictionary* status) {
            reply(status, nil);
        }];
    }];
}

- (void)permanentBlockManualDomains:(void(^)(NSArray<NSString*>* _Nullable domains, NSError* _Nullable error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) { reply(nil, connectError); return; }
        [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
            reply(nil, proxyError);
        }] permanentBlockManualDomainsWithReply:^(NSArray<NSString*>* domains) {
            reply(domains, nil);
        }];
    }];
}

- (void)permanentBlockManualDomainEntries:(void(^)(NSArray<NSDictionary*>* _Nullable entries, NSError* _Nullable error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) { reply(nil, connectError); return; }
        [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
            reply(nil, proxyError);
        }] permanentBlockManualDomainEntriesWithReply:^(NSArray<NSDictionary*>* entries) {
            reply(entries, nil);
        }];
    }];
}

- (void)permanentBlockCheckHostname:(NSString*)hostname reply:(void(^)(NSDictionary* _Nullable result, NSError* _Nullable error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) { reply(nil, connectError); return; }
        [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
            reply(nil, proxyError);
        }] permanentBlockCheckHostname: hostname reply:^(NSDictionary* result) {
            reply(result, nil);
        }];
    }];
}

- (void)startBlockWithControllingUID:(uid_t)controllingUID blocklist:(NSArray<NSString*>*)blocklist isAllowlist:(BOOL)isAllowlist endDate:(NSDate*)endDate blockSettings:(NSDictionary*)blockSettings reply:(void(^)(NSError* error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) {
            [SCSentry captureError: connectError];
            NSLog(@"Start block command failed with connection error: %@", connectError);
            reply(connectError);
        } else {
            [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
                NSLog(@"Start block command failed with remote object proxy error: %@", proxyError);
                [SCSentry captureError: proxyError];
                reply(proxyError);
            }] startBlockWithControllingUID: controllingUID blocklist: blocklist isAllowlist:isAllowlist endDate:endDate blockSettings: blockSettings authorization: self.authorization reply:^(NSError* error) {
                if (error != nil && ![SCMiscUtilities errorIsAuthCanceled: error]) {
                    NSLog(@"Start block failed with error = %@\n", error);
                    [SCSentry captureError: error];
                }
                reply(error);
            }];
        }
    }];
}

- (void)updateBlocklist:(NSArray<NSString*>*)newBlocklist reply:(void(^)(NSError* error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) {
            NSLog(@"Blocklist update failed with connection error: %@", connectError);
            [SCSentry captureError: connectError];
            reply(connectError);
        } else {
            [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
                NSLog(@"Blocklist update command failed with remote object proxy error: %@", proxyError);
                [SCSentry captureError: proxyError];
                reply(proxyError);
            }] updateBlocklist: newBlocklist authorization: self.authorization reply:^(NSError* error) {
                if (error != nil && ![SCMiscUtilities errorIsAuthCanceled: error]) {
                    NSLog(@"Blocklist update failed with error = %@\n", error);
                    [SCSentry captureError: error];
                }
                reply(error);
            }];
        }
    }];
}

- (void)updateBlockEndDate:(NSDate*)newEndDate reply:(void(^)(NSError* error))reply {
    [self connectAndExecuteCommandBlock:^(NSError * connectError) {
        if (connectError != nil) {
            NSLog(@"Block end date update failed with connection error: %@", connectError);
            [SCSentry captureError: connectError];
            reply(connectError);
        } else {
            [[self.daemonConnection remoteObjectProxyWithErrorHandler:^(NSError * proxyError) {
                NSLog(@"Block end date update command failed with remote object proxy error: %@", proxyError);
                [SCSentry captureError: proxyError];
                reply(proxyError);
            }] updateBlockEndDate: newEndDate authorization: self.authorization reply:^(NSError* error) {
                if (error != nil && ![SCMiscUtilities errorIsAuthCanceled: error]) {
                    NSLog(@"Block end date update failed with error = %@\n", error);
                    [SCSentry captureError: error];
                }
                reply(error);
            }];
        }
    }];
}

@end
