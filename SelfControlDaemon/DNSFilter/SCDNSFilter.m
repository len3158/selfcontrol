//
//  SCDNSFilter.m
//  selfcontrold
//

#import "SCDNSFilter.h"
#import "SCDNSServer.h"
#import "SCSystemDNS.h"
#import "SCDNSFirewall.h"
#import "SCBlocklistParser.h"
#import "SCDomainSet.h"
#import "SCHelperToolUtilities.h"

static const uint16_t kDNSPort = 53;

@interface SCDNSFilter ()
@property (nonatomic, strong) SCDNSServer* server;
@property (nonatomic, readwrite) BOOL running;
+ (void)flushOSDNSCacheInBackground;
@end

@implementation SCDNSFilter

+ (instancetype)sharedFilter {
    static SCDNSFilter* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SCDNSFilter new]; });
    return shared;
}

+ (NSArray<NSString*>*)domainsFromBlocklistEntries:(NSArray<NSString*>*)entries {
    NSMutableOrderedSet* domains = [NSMutableOrderedSet orderedSet];
    for (NSString* entry in entries) {
        if (![entry isKindOfClass: NSString.class]) continue;
        NSString* host = [entry stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSRange scheme = [host rangeOfString: @"://"];
        if (scheme.location != NSNotFound) host = [host substringFromIndex: NSMaxRange(scheme)];
        // cut a path, then a port ("example.com:443"); IPv6 literals contain ':' and are dropped anyway
        NSRange slash = [host rangeOfString: @"/"];
        if (slash.location != NSNotFound) host = [host substringToIndex: slash.location];
        NSRange colon = [host rangeOfString: @":"];
        if (colon.location != NSNotFound && [host rangeOfString: @":" options: NSBackwardsSearch].location == colon.location) {
            host = [host substringToIndex: colon.location];
        }
        NSString* d = [SCBlocklistParser normalizedDomain: host];
        if (d != nil) [domains addObject: d];
    }
    return domains.array;
}

- (BOOL)startWithBlocklist:(NSArray<NSString*>*)entries {
    return [self startWithBlockedDomains: [SCDNSFilter domainsFromBlocklistEntries: entries] allowedDomains: @[]];
}

- (BOOL)startWithBlockedDomains:(NSArray<NSString*>*)domains allowedDomains:(NSArray<NSString*>*)allowed {
    return [self startWithBlockedDomains: domains allowedDomains: allowed forcedDomains: @[]];
}

- (BOOL)startWithBlockedDomains:(NSArray<NSString*>*)domains allowedDomains:(NSArray<NSString*>*)allowed forcedDomains:(NSArray<NSString*>*)forced {
    if (self.server == nil) self.server = [SCDNSServer new];
    self.server.forcedDomains = [[SCDomainSet alloc] initWithDomains: forced];
    self.server.blockedDomains = [[SCDomainSet alloc] initWithDomains: domains];
    self.server.allowedDomains = [[SCDomainSet alloc] initWithDomains: allowed];
    self.server.upstreamServers = [SCSystemDNS upstreamServers];
    // counts only: never log the domains themselves
    NSLog(@"INFO: DNS filter list: %lu domains blocked, %lu allowed (all subdomains included), %lu upstream resolvers",
          (unsigned long)self.server.blockedDomains.count, (unsigned long)self.server.allowedDomains.count,
          (unsigned long)self.server.upstreamServers.count);

    if (domains.count == 0 && forced.count == 0) {
        [self stop];
        return YES;
    }

    NSError* err;
    if (!self.server.running && ![self.server startOnPort: kDNSPort error: &err]) {
        NSLog(@"ERROR: DNS filter could not start (%@); falling back to hosts/pf only", err.localizedDescription);
        return NO;
    }
    if (![SCSystemDNS redirectToLocalFilter]) {
        NSLog(@"ERROR: Could not point the system DNS at the filter; restoring");
        [self stop];
        return NO;
    }
    if (![SCDNSFirewall installWithUpstreams: self.server.upstreamServers]) {
        NSLog(@"WARNING: DNS filter's anti-bypass pf rules are not active");
    }
    self.running = YES;
    [SCDNSFilter flushOSDNSCacheInBackground];
    return YES;
}

// Flushing the OS DNS caches runs dscacheutil and killall, which can take 10+ seconds right
// after boot. The callers hold the daemon's request lock, so flush on a background queue
// instead: the app's requests (status, Check a site, changes) aren't kept waiting meanwhile.
+ (void)flushOSDNSCacheInBackground {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("com.len3158.selfcontrol.dnsflush", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{ [SCHelperToolUtilities clearOSDNSCache]; });
}

- (void)ensureRunning {
    if (!self.running || self.server == nil) return;
    self.server.upstreamServers = [SCSystemDNS upstreamServers];
    NSError* err;
    if (!self.server.running && ![self.server startOnPort: kDNSPort error: &err]) {
        NSLog(@"ERROR: DNS filter server could not restart: %@", err.localizedDescription);
        return;
    }
    if (![SCSystemDNS isRedirected]) {
        NSLog(@"INFO: System DNS no longer points at the filter; re-applying");
        [SCSystemDNS redirectToLocalFilter];
        [SCDNSFilter flushOSDNSCacheInBackground];
    }
    if (![SCDNSFirewall isInstalledForUpstreams: self.server.upstreamServers]) {
        NSLog(@"INFO: DNS filter pf rules missing or out of date; re-applying");
        [SCDNSFirewall installWithUpstreams: self.server.upstreamServers];
    }
}

- (void)stop {
    BOOL wasActive = self.running || [SCSystemDNS hasBackup];
    [SCSystemDNS restore];
    [SCDNSFirewall remove];
    [self.server stop];
    self.running = NO;
    if (wasActive) {
        // synchronous: the daemon may exit right after a stop
        [SCHelperToolUtilities clearOSDNSCache];
        NSLog(@"INFO: DNS filter stopped");
    }
}

+ (void)recoverIfNeeded {
    if ([SCSystemDNS hasBackup] || [SCDNSFirewall isInstalled]) {
        NSLog(@"INFO: Found DNS filter state left behind with no block running; restoring");
        [[SCDNSFilter sharedFilter] stop];
    }
}

@end
