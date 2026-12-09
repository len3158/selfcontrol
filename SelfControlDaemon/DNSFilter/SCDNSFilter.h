//
//  SCDNSFilter.h
//  selfcontrold
//
//  Runs the local DNS filter for the active block: the server on 127.0.0.1:53, the system
//  DNS redirect and the anti-bypass pf rules (Documentation/PermanentBlockDesign.md §2).
//  Blocked domains cover all their subdomains.
//
//  Order matters so lookups never hit a dead address:
//    start: server -> system DNS -> firewall
//    stop:  system DNS -> firewall -> server
//
//  Daemon-only. Call from the daemon's block methods (they hold the daemon lock).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCDNSFilter : NSObject

+ (instancetype)sharedFilter;

// Starts the filter (or updates its list) for these blocklist entries. Entries that
// aren't domain names (IP addresses, CIDR ranges) are left to pf. Returns NO if the
// filter couldn't start; the hosts-file and pf block still apply in that case.
- (BOOL)startWithBlocklist:(NSArray<NSString*>*)entries;

// Same, with already-normalized domains to block and domains that must never be blocked
// (both cover subdomains; allowed wins). Empty `blocked` stops the filter.
- (BOOL)startWithBlockedDomains:(NSArray<NSString*>*)blocked allowedDomains:(NSArray<NSString*>*)allowed;
// Same, plus domains blocked even if allowed. Runs if `blocked` or `forced` is non-empty.
- (BOOL)startWithBlockedDomains:(NSArray<NSString*>*)blocked allowedDomains:(NSArray<NSString*>*)allowed forcedDomains:(NSArray<NSString*>*)forced;

// Re-applies whatever is missing (system DNS changed back, pf rules flushed, server
// stopped) and refreshes the upstream resolvers. Called from the integrity check.
- (void)ensureRunning;

- (void)stop;

@property (nonatomic, readonly) BOOL running;

// At daemon start with no block active: undo a redirect or firewall left behind by a
// crash, so the Mac is never left pointing at a filter that isn't running.
+ (void)recoverIfNeeded;

// Turns blocklist entries ("example.com", "*.example.com", "example.com:443",
// "example.com/path") into normalized domains; drops IPs and invalid entries.
+ (NSArray<NSString*>*)domainsFromBlocklistEntries:(NSArray<NSString*>*)entries;

@end

NS_ASSUME_NONNULL_END
