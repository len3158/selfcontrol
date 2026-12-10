//
//  SCPermanentBlock.h
//  selfcontrold
//
//  The permanent block and its blocklist subscriptions
//  (Documentation/PermanentBlockDesign.md, sections 4-7).
//
//  State lives in SC_PERMANENT_STATE_PATH (root-only): list sources, domains added by hand,
//  domains removed from the block, protected domains, and whether the permanent block is
//  on. Each source's last good download is cached in SC_PERMANENT_LISTS_DIR, so blocking
//  works offline and right after a reboot.
//
//  Lists are fetched by the daemon only, once a day per source (plus random jitter), and an
//  update is applied only if it passes validation; otherwise the previous copy is kept.
//
//  Privacy: never log domains. Status dictionaries contain counts, URLs and dates only.
//
//  Daemon-only; not thread-safe: call with the daemon lock held (updates download on a
//  background queue and apply their result under the lock).
//

#import <Foundation/Foundation.h>
#import "SCDomainSet.h"

NS_ASSUME_NONNULL_BEGIN

// Keys of the change dictionary accepted by -applyChanges:error:
extern NSString* const SCPermanentChangeEnable;          // @YES: turn the permanent block on
extern NSString* const SCPermanentChangeAddSources;      // NSArray<NSString*> of list URLs (https)
extern NSString* const SCPermanentChangeRemoveSources;   // NSArray<NSString*> of list URLs
extern NSString* const SCPermanentChangeAddDomains;      // NSArray<NSString*>
extern NSString* const SCPermanentChangeRemoveDomains;   // NSArray<NSString*>
extern NSString* const SCPermanentChangeAddProtected;    // NSArray<NSString*>
extern NSString* const SCPermanentChangeRemoveProtected; // NSArray<NSString*>
extern NSString* const SCPermanentChangeUpdateNow;       // @YES: fetch every source now

@interface SCPermanentBlock : NSObject

+ (instancetype)sharedBlock;

@property (nonatomic, readonly) BOOL enabled;
// Make iCloud Private Relay unavailable while a block is active (user option, off by default)
@property (nonatomic, readonly) BOOL blockPrivateRelay;

// Validates and applies a change dictionary, then saves. Returns NO with an error for
// invalid input (e.g. a non-https URL); nothing is saved in that case.
- (BOOL)applyChanges:(NSDictionary*)changes error:(NSError**)error;

// Domains to block (cached lists + manual), and domains that must never be blocked
// (built-in and user protected, removed domains, the list sources' own hosts).
- (NSArray<NSString*>*)blockedDomains;
- (NSArray<NSString*>*)allowedDomains;

// The domains the user added by hand (not the subscribed lists' contents), for the app's
// "Show" button. Only ever sent to the signed app on request; never logged.
- (NSArray<NSString*>*)manualDomains;

// The domains added by hand with their trial end (if still on trial): [{domain, trialEndsAt?}].
- (NSArray<NSDictionary*>*)manualDomainEntries;

// Is `hostname` blocked by the permanent block, and by what? {"verdict": "blocked" |
// "allowed" | "notBlocked", "by": "your domains" | <list URL> | "protected" | "removed"}.
// Only answers about the name asked; never lists domains.
- (NSDictionary*)checkHostname:(NSString*)hostname;

// Counts, URLs and dates only (never domains). Safe to send to the app.
- (NSDictionary*)status;

// Fetches the sources that are due (or all, if `force`), validates and caches them.
// Calls `completion` on the main queue with YES if any cached list changed.
- (void)updateSourcesForce:(BOOL)force completion:(void(^)(BOOL changed))completion;

// Exposed for tests: the validation applied to a downloaded list.
+ (nullable NSString*)rejectionReasonForNewCount:(NSUInteger)newCount
                                    previousCount:(NSUInteger)previousCount
                                       validRatio:(double)validRatio;

@end

NS_ASSUME_NONNULL_END
