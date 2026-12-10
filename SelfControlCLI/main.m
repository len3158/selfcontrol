//
//  cli-main.m
//  SelfControl
//
//  Created by Charlie Stigler on 2/4/09.
//  Copyright 2009 Eyebeam.

// This file is part of SelfControl.
//
// SelfControl is free software:  you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.

// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.

#import "PacketFilter.h"
#import "SCHelperToolUtilities.h"
#import "SCSettings.h"
#import "SCXPCClient.h"
#import "SCPermanentBlockKeys.h"
#import "SCBlockFileReaderWriter.h"
#import <sysexits.h>
#import "XPMArguments.h"

// The main method which deals which most of the logic flow and execution of
// the CLI tool.
// Dates aren't valid JSON: turn them into ISO 8601 strings, recursively.
static id SCJSONSafe(id obj) {
    if ([obj isKindOfClass: NSDate.class]) return [[NSISO8601DateFormatter new] stringFromDate: obj];
    if ([obj isKindOfClass: NSDictionary.class]) {
        NSMutableDictionary* d = [NSMutableDictionary dictionary];
        [(NSDictionary*)obj enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL* stop) { d[k] = SCJSONSafe(v); }];
        return d;
    }
    if ([obj isKindOfClass: NSArray.class]) {
        NSMutableArray* a = [NSMutableArray array];
        for (id v in obj) [a addObject: SCJSONSafe(v)];
        return a;
    }
    return obj;
}

int main(int argc, char* argv[]) {
    [SCSentry startSentry: SC_CLI_BUNDLE_ID];

    @autoreleasepool {
        XPMArgumentSignature
          * controllingUIDSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--uid]="],
          * startSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[start --start --install]"],
          * blocklistSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--blocklist -b]="],
          * blockEndDateSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--enddate -d]="],
          * blockSettingsSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--settings -s]="],
          * removeSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[remove --remove]"],
          * printSettingsSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[print-settings --printsettings -p]"],
          * isRunningSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[is-running --isrunning -r]"],
          * versionSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[version --version -v]"],
          * installHelperSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[install-helper --install-helper]"],
          * permanentSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[permanent --permanent]"],
          * permEnableSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--enable]"],
          * permUpdateSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--update]"],
          * permAddListSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--subscribe]="],
          * permRemoveListSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--unsubscribe]="],
          * permAddSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--block]="],
          * permRemoveSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--unblock]="],
          * permProtectSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--protect]="],
          * permUnprotectSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--unprotect]="],
          * permRelayOnSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--stoprelay]"],
          * permRelayOffSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--allowrelay]"],
          * permTrialRemoveSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--trialremove]="],
          * permTrialUnsubscribeSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--trialunsubscribe]="],
          * permCommitSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--commit]="],
          * permCommitListSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--commitlist]="],
          * permCheckSig = [XPMArgumentSignature argumentSignatureWithFormat:@"[--check]="];
        NSArray * signatures = @[controllingUIDSig, startSig, blocklistSig, blockEndDateSig, blockSettingsSig, removeSig, printSettingsSig, isRunningSig, versionSig, installHelperSig,
                                 permanentSig, permEnableSig, permUpdateSig, permAddListSig, permRemoveListSig, permAddSig, permRemoveSig, permProtectSig, permUnprotectSig, permRelayOnSig, permRelayOffSig,
                                 permTrialRemoveSig, permTrialUnsubscribeSig, permCommitSig, permCommitListSig, permCheckSig];
        XPMArgumentPackage * arguments = [[NSProcessInfo processInfo] xpmargs_parseArgumentsWithSignatures:signatures];
        
        // We'll need the controlling UID to know what settings to read
        // try reading it from the command-line, otherwise if we're not root we use the current uid
        uid_t controllingUID = (uid_t)[[arguments firstObjectForSignature: controllingUIDSig] intValue];
        if (controllingUID <= 0) {
            // for legacy reasons, we'll also take an unlabeled argument that looks like an UID
            // (this makes us backwards-compatible with SC versions pre-4.0)
            for (NSString* uncapturedArg in arguments.uncapturedValues) {
                NSRange range = [uncapturedArg rangeOfString: @"^[0-9]{3}$" options: NSRegularExpressionSearch];
                if (range.location != NSNotFound) {
                    controllingUID = (uid_t)[uncapturedArg intValue];
                }
            }
        }
        if (controllingUID <= 0) {
            controllingUID = getuid();
        }

        SCSettings* settings = [SCSettings sharedSettings];
        
        NSDictionary* defaultsDict;
        // if we're running as root/sudo and we have a controlling UID, use defaults for the controlling user (legacy behavior)
        // otherwise, just use the current user's defaults (modern behavior)
        if (geteuid() == 0 && controllingUID > 0) {
            defaultsDict = [SCMiscUtilities defaultsDictForUser: controllingUID];
        } else {
            NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
            [defaults registerDefaults: SCConstants.defaultUserDefaults];
            defaultsDict = defaults.dictionaryRepresentation;
        }
        
		if([arguments booleanValueForSignature: startSig]) {
            [SCSentry addBreadcrumb: @"CLI method --install called" category: @"cli"];

            if ([SCBlockUtilities anyBlockIsRunning]) {
                NSLog(@"ERROR: Block is already running");
                exit(EX_CONFIG);
            }

            NSArray* blocklist;
            NSDate* blockEndDate;
            BOOL blockAsWhitelist = NO;
            NSMutableDictionary* blockSettings;

            // there are two ways we can read in the core block parameters (Blocklist, BlockEndDate, BlockAsWhitelist):
            // 1) we can receive them as command-line arguments, including a path to a blocklist file
            // 2) we can read them from user defaults (for legacy support, don't encourage this)
            NSString* pathToBlocklistFile = [arguments firstObjectForSignature: blocklistSig];
            NSDate* blockEndDateArg = [[NSISO8601DateFormatter new] dateFromString: [arguments firstObjectForSignature: blockEndDateSig]];

            // if we didn't get a valid block end date in the future, try our next approach: legacy unlabeled arguments
            // this is for backwards compatibility. In SC pre-4.0, this used to be called as --install {uid} {pathToBlocklistFile} {blockEndDate}
            // we'll sidestep XPMArgumentParser here because the legacy stuff was dumber and just dealt with args by index
            if ((pathToBlocklistFile == nil || blockEndDateArg == nil || [blockEndDateArg timeIntervalSinceNow] < 1)
                && (argv[3] != NULL && argv[4] != NULL)) {
                
                pathToBlocklistFile = @(argv[3]);
                blockEndDateArg = [[NSISO8601DateFormatter new] dateFromString: @(argv[4])];
                NSLog(@"created legacy block end date %@ from %@", blockEndDateArg, @(argv[4]));
            }
            
            // if we got valid block arguments from the command-line, read in that file
            if (pathToBlocklistFile != nil && blockEndDateArg != nil && [blockEndDateArg timeIntervalSinceNow] >= 1) {
                blockEndDate = blockEndDateArg;
                NSDictionary* readProperties = [SCBlockFileReaderWriter readBlocklistFromFile: [NSURL fileURLWithPath: pathToBlocklistFile]];
                
                if (readProperties == nil) {
                    NSLog(@"ERROR: Block could not be read from file %@", pathToBlocklistFile);
                    exit(EX_IOERR);
                }
                
                blocklist = readProperties[@"Blocklist"];
                blockAsWhitelist = [readProperties[@"BlockAsWhitelist"] boolValue];
            } else {
                // if the command-line had nothing from us, we'll try to pull them from defaults
                blocklist = defaultsDict[@"Blocklist"];
                blockAsWhitelist = [defaultsDict[@"BlockAsWhitelist"] boolValue];
                
                NSTimeInterval blockDurationSecs = MAX([defaultsDict[@"BlockDuration"] intValue] * 60, 0);
                blockEndDate = [NSDate dateWithTimeIntervalSinceNow: blockDurationSecs];
            }
            
            // read in the other block settings, starting with defaults
            NSDictionary* blockSettingsFromDefaults = @{
                @"ClearCaches": defaultsDict[@"ClearCaches"],
                @"AllowLocalNetworks": defaultsDict[@"AllowLocalNetworks"],
                @"EvaluateCommonSubdomains": defaultsDict[@"EvaluateCommonSubdomains"],
                @"IncludeLinkedDomains": defaultsDict[@"IncludeLinkedDomains"],
                @"BlockSoundShouldPlay": defaultsDict[@"BlockSoundShouldPlay"],
                @"BlockSound": defaultsDict[@"BlockSound"],
                @"EnableErrorReporting": defaultsDict[@"EnableErrorReporting"]
            };
            blockSettings = [blockSettingsFromDefaults mutableCopy];

            // but if settings were passed in command line args, those take top priority
            NSString* argSettingsString = [arguments firstObjectForSignature: blockSettingsSig];
            if (argSettingsString != nil) {
                NSError* jsonParseErr = nil;
                NSDictionary* jsonSettings = [NSJSONSerialization JSONObjectWithData: [argSettingsString dataUsingEncoding: NSUTF8StringEncoding]
                                                                         options: 0
                                                                           error: &jsonParseErr];
                if (jsonSettings == nil) {
                    NSLog(@"ERROR: Failed to parse JSON settings string with error %@", jsonParseErr.localizedDescription);
                    exit(EX_USAGE);
                }
                
                for (NSString* key in blockSettingsFromDefaults) {
                    if (jsonSettings[key] != nil) {
                        blockSettings[key] = jsonSettings[key];
                    }
                }
            }

            if(([blocklist count] == 0 && !blockAsWhitelist) || [blockEndDate timeIntervalSinceNow] < 1) {
                // ya can't start a block without a blocklist, and it can't run for less than a second
                // because that's silly
                NSLog(@"ERROR: Blocklist is empty, or block does not end in the future (%lu entries, %@).", (unsigned long)blocklist.count, blockEndDate);
                exit(EX_CONFIG);
            }

            SCXPCClient* xpc = [SCXPCClient new];

            // use a semaphore to make sure the command-line tool doesn't exit
            // while our blocks are still running
            dispatch_semaphore_t installingBlockSema = dispatch_semaphore_create(0);

            // never hang forever: if the daemon can't be reached (e.g. launchd can't start it),
            // fail with an error instead of waiting indefinitely
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
                NSLog(@"ERROR: Timed out after 120 seconds waiting for the SelfControl daemon to start the block.");
                exit(EX_SOFTWARE);
            });

            [xpc installDaemon:^(NSError * _Nonnull error) {
                if (error != nil) {
                    NSLog(@"ERROR: Failed to install daemon with error %@", error);
                    exit(EX_SOFTWARE);
                    return;
                } else {
                    // ok, the new helper tool is installed! refresh the connection, then it's time to start the block
                    [xpc refreshConnectionAndRun:^{
                        NSLog(@"Refreshed connection and ready to start block!");
                        [xpc startBlockWithControllingUID: controllingUID
                                                     blocklist: blocklist
                                                   isAllowlist: blockAsWhitelist
                                                       endDate: blockEndDate
                                                 blockSettings: blockSettings
                                                         reply:^(NSError * _Nonnull error) {
                            if (error != nil) {
                                NSLog(@"ERROR: Daemon failed to start block with error %@", error);
                                exit(EX_SOFTWARE);
                                return;
                            }

                            NSLog(@"INFO: Block successfully added.");
                            dispatch_semaphore_signal(installingBlockSema);
                        }];
                    }];
                }
            }];
            
            // obj-c could decide to run our things on the main thread, or not, so be careful
            // but don't let us continue until the block has executed
            if (![NSThread isMainThread]) {
                dispatch_semaphore_wait(installingBlockSema, DISPATCH_TIME_FOREVER);
            } else {
                while (dispatch_semaphore_wait(installingBlockSema, DISPATCH_TIME_NOW)) {
                    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate: [NSDate date]];
                }
            }
        } else if([arguments booleanValueForSignature: removeSig]) {
            [SCSentry addBreadcrumb: @"CLI method --remove called" category: @"cli"];
			// So you think you can rid yourself of SelfControl just like that?
			NSLog(@"INFO: Nice try.");
            exit(EX_UNAVAILABLE);
        } else if ([arguments booleanValueForSignature: printSettingsSig]) {
            [SCSentry addBreadcrumb: @"CLI method --print-settings called" category: @"cli"];
            NSLog(@" - Printing SelfControl secured settings for debug: - ");
            NSLog(@"%@", [settings dictionaryRepresentation]);
        } else if ([arguments booleanValueForSignature: isRunningSig]) {
            [SCSentry addBreadcrumb: @"CLI method --is-running called" category: @"cli"];
            BOOL blockIsRunning = [SCBlockUtilities anyBlockIsRunning];
            NSLog(@"%@", blockIsRunning ? @"YES" : @"NO");
        } else if ([arguments booleanValueForSignature: installHelperSig]) {
            // (Re)register the helper daemon without starting a block, e.g. right after
            // installing a new build. Exit codes: 0 = running, 75 (EX_TEMPFAIL) = registered
            // but macOS needs a restart before it will start it, 1 = failed.
            [SCSentry addBreadcrumb: @"CLI method --install-helper called" category: @"cli"];
            SCXPCClient* xpc = [SCXPCClient new];
            __block int status = -1;
            [xpc installDaemon:^(NSError * _Nullable error) {
                if (error == nil) {
                    NSLog(@"INFO: Helper daemon is installed and running.");
                    status = EX_OK;
                } else if (error.code == 503) {
                    NSLog(@"INFO: Helper daemon registered; restart the Mac to finish installing it.");
                    status = EX_TEMPFAIL;
                } else {
                    NSLog(@"ERROR: Installing the helper daemon failed: %@", error);
                    status = 1;
                }
            }];
            while (status < 0) {
                [[NSRunLoop currentRunLoop] runMode: NSDefaultRunLoopMode beforeDate: [NSDate dateWithTimeIntervalSinceNow: 0.1]];
            }
            exit(status);
        } else if ([arguments booleanValueForSignature: permanentSig]) {
            // Permanent block / blocklist subscriptions. Values may be comma-separated.
            // No changes = print the status (counts, list URLs, dates; never domains).
            [SCSentry addBreadcrumb: @"CLI method --permanent called" category: @"cli"];
            NSArray* (^values)(XPMArgumentSignature*) = ^NSArray*(XPMArgumentSignature* sig) {
                NSString* v = [arguments firstObjectForSignature: sig];
                if (v.length == 0) return nil;
                NSMutableArray* out = [NSMutableArray array];
                for (NSString* part in [v componentsSeparatedByString: @","]) {
                    NSString* t = [part stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceCharacterSet];
                    if (t.length) [out addObject: t];
                }
                return out;
            };
            NSMutableDictionary* changes = [NSMutableDictionary dictionary];
            if ([arguments booleanValueForSignature: permEnableSig]) changes[SC_PERMANENT_CHANGE_ENABLE] = @YES;
            if ([arguments booleanValueForSignature: permUpdateSig]) changes[SC_PERMANENT_CHANGE_UPDATE_NOW] = @YES;
            if ([arguments booleanValueForSignature: permRelayOnSig]) changes[SC_PERMANENT_CHANGE_BLOCK_PRIVATE_RELAY] = @YES;
            if ([arguments booleanValueForSignature: permRelayOffSig]) changes[SC_PERMANENT_CHANGE_BLOCK_PRIVATE_RELAY] = @NO;
            NSDictionary* listArgs = @{SC_PERMANENT_CHANGE_ADD_SOURCES: permAddListSig, SC_PERMANENT_CHANGE_REMOVE_SOURCES: permRemoveListSig,
                                       SC_PERMANENT_CHANGE_ADD_DOMAINS: permAddSig, SC_PERMANENT_CHANGE_REMOVE_DOMAINS: permRemoveSig,
                                       SC_PERMANENT_CHANGE_ADD_PROTECTED: permProtectSig, SC_PERMANENT_CHANGE_REMOVE_PROTECTED: permUnprotectSig,
                                       SC_PERMANENT_CHANGE_TRIAL_REMOVE_DOMAINS: permTrialRemoveSig, SC_PERMANENT_CHANGE_TRIAL_REMOVE_SOURCES: permTrialUnsubscribeSig,
                                       SC_PERMANENT_CHANGE_COMMIT_DOMAINS: permCommitSig, SC_PERMANENT_CHANGE_COMMIT_SOURCES: permCommitListSig};
            for (NSString* key in listArgs) {
                NSArray* v = values(listArgs[key]);
                if (v) changes[key] = v;
            }

            SCXPCClient* xpc = [SCXPCClient new];
            __block int status = -1;
            void (^printStatus)(void) = ^{
                [xpc permanentBlockStatus:^(NSDictionary* st, NSError* err) {
                    if (err != nil || st == nil) { NSLog(@"ERROR: Couldn't read the permanent block status: %@", err); status = 1; return; }
                    NSData* json = [NSJSONSerialization dataWithJSONObject: SCJSONSafe(st) options: NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error: nil];
                    printf("%s\n", [[NSString alloc] initWithData: json encoding: NSUTF8StringEncoding].UTF8String);
                    status = EX_OK;
                }];
            };
            NSString* checkHost = [arguments firstObjectForSignature: permCheckSig];
            if (checkHost.length > 0) {
                [xpc permanentBlockCheckHostname: checkHost reply:^(NSDictionary* result, NSError* err) {
                    if (err != nil || result == nil) { NSLog(@"ERROR: Couldn't check: %@", err); status = 1; return; }
                    NSData* json = [NSJSONSerialization dataWithJSONObject: SCJSONSafe(result) options: NSJSONWritingSortedKeys error: nil];
                    printf("%s\n", [[NSString alloc] initWithData: json encoding: NSUTF8StringEncoding].UTF8String);
                    status = EX_OK;
                }];
            } else if (changes.count == 0) {
                printStatus();
            } else {
                [xpc installDaemon:^(NSError* installErr) {
                    if (installErr != nil) { NSLog(@"ERROR: Failed to install daemon with error %@", installErr); status = EX_SOFTWARE; return; }
                    [xpc refreshConnectionAndRun:^{
                        [xpc updatePermanentBlock: changes reply:^(NSError* err) {
                            if (err != nil) { NSLog(@"ERROR: %@", err.localizedDescription); status = EX_SOFTWARE; return; }
                            NSLog(@"INFO: Permanent block updated.");
                            printStatus();
                        }];
                    }];
                }];
            }
            NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow: 600];   // list downloads can take a while
            while (status < 0 && [deadline timeIntervalSinceNow] > 0) {
                [[NSRunLoop currentRunLoop] runMode: NSDefaultRunLoopMode beforeDate: [NSDate dateWithTimeIntervalSinceNow: 0.1]];
            }
            exit(status < 0 ? EX_SOFTWARE : status);
        } else if ([arguments booleanValueForSignature: versionSig]) {
            [SCSentry addBreadcrumb: @"CLI method --version called" category: @"cli"];
            NSLog(SELFCONTROL_VERSION_STRING);
        } else {
            // help / usage message
            printf("SelfControl CLI Tool v%s\n", [SELFCONTROL_VERSION_STRING UTF8String]);
            printf("Usage: selfcontrol-cli [--uid <controlling user ID>] <command> [<args>]\n\n");
            printf("Valid commands:\n");
            printf("\n    start --> starts a SelfControl block\n");
            printf("    install-helper --> (re)registers the helper daemon without starting a block (run with sudo)\n");
            printf("    permanent --> status of the permanent block; with sudo and any of:\n");
            printf("        --enable  --update  --subscribe <https:// or file:// list URL>  --unsubscribe <URL>\n");
            printf("        --block <domain>  --unblock <domain>  --protect <domain>  --unprotect <domain>   (comma-separated lists OK)\n");
            printf("        --stoprelay / --allowrelay   stop / allow iCloud Private Relay while a block is active\n");
            printf("        --trialremove <domain>  --trialunsubscribe <URL>   remove during the 24-hour trial (no wait)\n");
            printf("        --commit <domain>  --commitlist <URL>   end the trial now\n");
            printf("        --check <domain>   is it blocked, and by what? (no sudo needed)\n");
            printf("        --blocklist <path to saved blocklist file>\n");
            printf("        --enddate <specified end date for block in ISO8601 format>\n");
            printf("        --settings <other block settings in JSON format>\n");
            printf("\n    is-running --> prints YES if a SelfControl block is currently running, or NO otherwise\n");
            printf("\n    print-settings --> prints the SelfControl settings being used for the active block (for debug purposes)\n");
            printf("\n    version --> prints the version of the SelfControl CLI tool\n");
            printf("\n");
            printf("--uid argument MUST be specified and set to the controlling user ID if selfcontrol-cli is being run as root. Otherwise, it does not need to be set.\n\n");
            printf("Example start command: selfcontrol-cli start --blocklist /path/to/blocklist.selfcontrol --enddate 2021-02-12T06:53:00Z\n");
        }

        // final sync before we exit
        exit(EXIT_SUCCESS);
	}
}
