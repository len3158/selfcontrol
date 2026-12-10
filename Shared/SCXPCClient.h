//
//  SCAppXPC.h
//  SelfControl
//
//  Created by Charlie Stigler on 7/4/20.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCXPCClient : NSObject

- (void)connectToHelperTool;
- (void)installDaemon:(void(^)(NSError*))callback;
- (void)reinstallDaemon:(void(^)(NSError*))callback;
// Calls back on the main queue: YES if the daemon answers with a version at least as new
// as the app's within a few seconds. Never waits forever.
- (void)checkDaemonResponds:(void(^)(BOOL responds))callback;
- (void)refreshConnectionAndRun:(void(^)(void))callback;
- (void)connectAndExecuteCommandBlock:(void(^)(NSError *))commandBlock;

- (void)getVersion:(void(^)(NSString* version, NSError* error))reply;

// Permanent block and blocklist subscriptions (change keys: see SCPermanentBlock.h)
- (void)updatePermanentBlock:(NSDictionary*)changes reply:(void(^)(NSError* _Nullable error))reply;
- (void)permanentBlockStatus:(void(^)(NSDictionary* _Nullable status, NSError* _Nullable error))reply;
- (void)permanentBlockManualDomains:(void(^)(NSArray<NSString*>* _Nullable domains, NSError* _Nullable error))reply;
- (void)permanentBlockManualDomainEntries:(void(^)(NSArray<NSDictionary*>* _Nullable entries, NSError* _Nullable error))reply;
- (void)permanentBlockCheckHostname:(NSString*)hostname reply:(void(^)(NSDictionary* _Nullable result, NSError* _Nullable error))reply;
- (void)startBlockWithControllingUID:(uid_t)controllingUID blocklist:(NSArray<NSString*>*)blocklist isAllowlist:(BOOL)isAllowlist endDate:(NSDate*)endDate blockSettings:(NSDictionary*)blockSettings reply:(void(^)(NSError* error))reply;
- (void)updateBlocklist:(NSArray<NSString*>*)newBlocklist reply:(void(^)(NSError* error))reply;
- (void)updateBlockEndDate:(NSDate*)newEndDate reply:(void(^)(NSError* error))reply;

@end

NS_ASSUME_NONNULL_END
