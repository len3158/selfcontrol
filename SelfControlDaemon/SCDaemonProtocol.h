//
//  SCDaemonProtocol.h
//  selfcontrold
//
//  Created by Charlie Stigler on 5/30/20.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol SCDaemonProtocol <NSObject>

// XPC method to start block
- (void)startBlockWithControllingUID:(uid_t)controllingUID blocklist:(NSArray<NSString*>*)blocklist isAllowlist:(BOOL)isAllowlist endDate:(NSDate*)endDate blockSettings:(NSDictionary*)blockSettings authorization:(NSData *)authData reply:(void(^)(NSError* error))reply;

// XPC method to add to blocklist
- (void)updateBlocklist:(NSArray<NSString*>*)newBlocklist authorization:(NSData *)authData reply:(void(^)(NSError* error))reply;

// XPC method to extend block
- (void)updateBlockEndDate:(NSDate*)newEndDate authorization:(NSData *)authData reply:(void(^)(NSError* error))reply;

// XPC method to change the permanent block / blocklist subscriptions (keys in SCPermanentBlock.h)
- (void)updatePermanentBlock:(NSDictionary*)changes authorization:(NSData *)authData reply:(void(^)(NSError* error))reply;

// XPC method to read the permanent block's status (counts, list URLs and dates; never domains)
- (void)permanentBlockStatusWithReply:(void(^)(NSDictionary* status))reply;

// XPC method to read the domains the user added by hand to the permanent block (for the
// app's "Show" button; the connection only accepts the signed app and CLI)
- (void)permanentBlockManualDomainsWithReply:(void(^)(NSArray<NSString*>* domains))reply;

// The same, with each domain's trial end while still on trial: [{domain, trialEndsAt?}]
- (void)permanentBlockManualDomainEntriesWithReply:(void(^)(NSArray<NSDictionary*>* entries))reply;

// Is this one hostname blocked by the permanent block, and by which list? (Answers only
// about the name asked; never returns other domains.)
- (void)permanentBlockCheckHostname:(NSString*)hostname reply:(void(^)(NSDictionary* result))reply;

// XPC method to get version of the installed daemon
- (void)getVersionWithReply:(void(^)(NSString * version))reply;

@end

NS_ASSUME_NONNULL_END
