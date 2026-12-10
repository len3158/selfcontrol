//
//  SCPermanentClient.h
//  SelfControl
//
//  App-side access to the daemon's permanent block: status (no password needed) and
//  changes (admin password, same right as modifying a block). Completion blocks always run
//  on the main queue, and status never waits more than a few seconds.
//

#import <Foundation/Foundation.h>
#import "SCPermanentBlockKeys.h"

NS_ASSUME_NONNULL_BEGIN

@interface SCPermanentClient : NSObject

+ (instancetype)sharedClient;

// nil status if the daemon isn't installed or didn't answer.
- (void)fetchStatus:(void(^)(NSDictionary* _Nullable status))completion;

// The domains the user added by hand; nil if the daemon didn't answer.
- (void)fetchManualDomains:(void(^)(NSArray<NSString*>* _Nullable domains))completion;

// The same with trial ends: [{domain, trialEndsAt?}]; nil if the daemon didn't answer (or is
// an older helper without trials).
- (void)fetchManualDomainEntries:(void(^)(NSArray<NSDictionary*>* _Nullable entries))completion;

// Whether one hostname is blocked, and by what ({verdict, by?}); nil if no answer.
- (void)checkHostname:(NSString*)hostname completion:(void(^)(NSDictionary* _Nullable result))completion;

// Installs/registers the helper if needed, then applies the change. Fetching lists can
// take a while when sources are added or updated.
- (void)applyChanges:(NSDictionary*)changes completion:(void(^)(NSError* _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
