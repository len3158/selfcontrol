//
//  SCPermanentClient.m
//  SelfControl
//

#import "SCPermanentClient.h"
#import "SCXPCClient.h"

@interface SCPermanentClient ()
@property (nonatomic, strong) SCXPCClient* xpc;
@end

@implementation SCPermanentClient

+ (instancetype)sharedClient {
    static SCPermanentClient* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SCPermanentClient new]; });
    return shared;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _xpc = [SCXPCClient new];
    return self;
}

- (void)fetchStatus:(void(^)(NSDictionary* _Nullable))completion {
    __block BOOL done = NO;
    void (^finish)(NSDictionary*) = ^(NSDictionary* status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) return;
            done = YES;
            completion(status);
        });
    };
    // without the helper there's no permanent block; don't wait forever for it
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ finish(nil); });
    [self.xpc permanentBlockStatus:^(NSDictionary* status, NSError* error) {
        finish(error ? nil : status);
    }];
}

- (void)fetchManualDomains:(void(^)(NSArray<NSString*>* _Nullable))completion {
    __block BOOL done = NO;
    void (^finish)(NSArray*) = ^(NSArray* domains) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) return; done = YES; completion(domains); });
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ finish(nil); });
    [self.xpc permanentBlockManualDomains:^(NSArray* domains, NSError* error) { finish(error ? nil : domains); }];
}

- (void)fetchManualDomainEntries:(void(^)(NSArray<NSDictionary*>* _Nullable))completion {
    __block BOOL done = NO;
    void (^finish)(NSArray*) = ^(NSArray* entries) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) return; done = YES; completion(entries); });
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ finish(nil); });
    [self.xpc permanentBlockManualDomainEntries:^(NSArray* entries, NSError* error) { finish(error ? nil : entries); }];
}

- (void)checkHostname:(NSString*)hostname completion:(void(^)(NSDictionary* _Nullable))completion {
    __block BOOL done = NO;
    void (^finish)(NSDictionary*) = ^(NSDictionary* result) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) return; done = YES; completion(result); });
    };
    // the first check of a big list builds its lookup set (a couple of seconds)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ finish(nil); });
    [self.xpc permanentBlockCheckHostname: hostname reply:^(NSDictionary* result, NSError* error) { finish(error ? nil : result); }];
}

- (void)applyChanges:(NSDictionary*)changes completion:(void(^)(NSError* _Nullable))completion {
    void (^finish)(NSError*) = ^(NSError* error) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
    };
    [self.xpc installDaemon:^(NSError* installError) {
        if (installError != nil) { finish(installError); return; }
        [self.xpc refreshConnectionAndRun:^{
            [self.xpc updatePermanentBlock: changes reply:^(NSError* error) { finish(error); }];
        }];
    }];
}

@end
