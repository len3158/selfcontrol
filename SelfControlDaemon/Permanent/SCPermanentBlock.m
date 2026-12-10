//
//  SCPermanentBlock.m
//  selfcontrold
//

#import "SCPermanentBlock.h"
#import "SCBlocklistParser.h"
#import "SCPermanentBlockKeys.h"
#import <CommonCrypto/CommonDigest.h>

NSString* const SCPermanentChangeEnable          = SC_PERMANENT_CHANGE_ENABLE;
NSString* const SCPermanentChangeAddSources      = SC_PERMANENT_CHANGE_ADD_SOURCES;
NSString* const SCPermanentChangeRemoveSources   = SC_PERMANENT_CHANGE_REMOVE_SOURCES;
NSString* const SCPermanentChangeAddDomains      = SC_PERMANENT_CHANGE_ADD_DOMAINS;
NSString* const SCPermanentChangeRemoveDomains   = SC_PERMANENT_CHANGE_REMOVE_DOMAINS;
NSString* const SCPermanentChangeAddProtected    = SC_PERMANENT_CHANGE_ADD_PROTECTED;
NSString* const SCPermanentChangeRemoveProtected = SC_PERMANENT_CHANGE_REMOVE_PROTECTED;
NSString* const SCPermanentChangeUpdateNow       = SC_PERMANENT_CHANGE_UPDATE_NOW;

static NSTimeInterval const kUpdateInterval = 24 * 60 * 60;   // once a day per source
static NSTimeInterval const kMaxJitter = 2 * 60 * 60;          // spread updates over 2 hours
static NSTimeInterval const kRetryAfterFailure = 60 * 60;      // retry a failed source after an hour
static NSUInteger const kMaxListBytes = 64 * 1024 * 1024;

// Never blocked, whatever a list says: so a bad list can't break the Mac, its updates or
// the way to fix things. Covers subdomains. (The list sources' own hosts are added too.)
static NSArray<NSString*>* SCBuiltInProtectedDomains(void) {
    return @[@"apple.com", @"icloud.com", @"icloud-content.com", @"mzstatic.com", @"apple-cloudkit.com",
             @"cdn-apple.com", @"aaplimg.com", @"apple-dns.net", @"github.com", @"githubusercontent.com"];
}

@interface SCPermanentBlock ()
@property (nonatomic, strong) NSMutableDictionary* state;
@property (nonatomic) BOOL updateInProgress;
@property (nonatomic, strong) NSMutableDictionary<NSString*, SCDomainSet*>* sourceSets;   // for checkHostname:
@end

@implementation SCPermanentBlock

+ (instancetype)sharedBlock {
    static SCPermanentBlock* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SCPermanentBlock new]; });
    return shared;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    NSDictionary* saved = [NSDictionary dictionaryWithContentsOfFile: SC_PERMANENT_STATE_PATH];
    _state = saved ? [saved mutableCopy] : [NSMutableDictionary dictionary];
    _state[@"manualAddedAt"] = [_state[@"manualAddedAt"] isKindOfClass: NSDictionary.class] ? [_state[@"manualAddedAt"] mutableCopy] : [NSMutableDictionary dictionary];
    _sourceSets = [NSMutableDictionary dictionary];
    for (NSString* key in @[@"sources", @"manualDomains", @"removedDomains", @"protectedDomains"]) {
        _state[key] = [_state[key] isKindOfClass: NSArray.class] ? [_state[key] mutableCopy] : [NSMutableArray array];
    }
    NSMutableArray* sources = [NSMutableArray array];
    for (NSDictionary* s in _state[@"sources"]) [sources addObject: [s mutableCopy]];
    _state[@"sources"] = sources;
    return self;
}

- (BOOL)enabled {
    return [self.state[@"enabled"] boolValue];
}

- (BOOL)blockPrivateRelay {
    return [self.state[@"blockPrivateRelay"] boolValue];
}

#pragma mark - Persistence

- (BOOL)save {
    NSError* err;
    NSData* data = [NSPropertyListSerialization dataWithPropertyList: self.state format: NSPropertyListBinaryFormat_v1_0 options: 0 error: &err];
    if (data == nil || ![data writeToFile: SC_PERMANENT_STATE_PATH options: NSDataWritingAtomic error: &err]) {
        NSLog(@"ERROR: Could not save the permanent block state: %@", err);
        return NO;
    }
    NSFileManager* fm = NSFileManager.defaultManager;
    [fm setAttributes: @{NSFilePosixPermissions: @0600, NSFileOwnerAccountID: @0} ofItemAtPath: SC_PERMANENT_STATE_PATH error: nil];
    if (self.enabled) {
        [fm createFileAtPath: SC_PERMANENT_MARKER_PATH contents: [NSData data] attributes: @{NSFilePosixPermissions: @0644}];
    } else {
        [fm removeItemAtPath: SC_PERMANENT_MARKER_PATH error: nil];
    }
    return YES;
}

+ (NSString*)cachePathForURL:(NSString*)url {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    NSData* d = [url dataUsingEncoding: NSUTF8StringEncoding];
    CC_SHA256(d.bytes, (CC_LONG)d.length, digest);
    NSMutableString* name = [NSMutableString string];
    for (int i = 0; i < 16; i++) [name appendFormat: @"%02x", digest[i]];
    return [SC_PERMANENT_LISTS_DIR stringByAppendingPathComponent: [name stringByAppendingString: @".txt"]];
}

+ (NSString*)sha256OfData:(NSData*)data {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString* hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat: @"%02x", digest[i]];
    return hex;
}

#pragma mark - Changes

static NSError* SCPermanentError(NSString* message) {
    return [NSError errorWithDomain: @"SCPermanentBlock" code: 1 userInfo: @{NSLocalizedDescriptionKey: message}];
}

// Normalizes an array of domains; fails on the first invalid one (without echoing it).
static NSArray<NSString*>* SCNormalizedDomains(id value, NSError** error) {
    if (value == nil) return @[];
    if (![value isKindOfClass: NSArray.class]) { if (error) *error = SCPermanentError(@"Expected a list of domains"); return nil; }
    NSMutableArray* out = [NSMutableArray array];
    for (id entry in value) {
        NSString* d = [entry isKindOfClass: NSString.class] ? [SCBlocklistParser normalizedDomain: entry] : nil;
        if (d == nil) { if (error) *error = SCPermanentError(@"One of the entries isn't a valid domain name"); return nil; }
        [out addObject: d];
    }
    return out;
}

static NSArray<NSString*>* SCValidSourceURLs(id value, NSError** error) {
    if (value == nil) return @[];
    if (![value isKindOfClass: NSArray.class]) { if (error) *error = SCPermanentError(@"Expected a list of URLs"); return nil; }
    NSMutableArray* out = [NSMutableArray array];
    for (id entry in value) {
        NSURL* url = [entry isKindOfClass: NSString.class] ? [NSURL URLWithString: entry] : nil;
        NSString* scheme = url.scheme.lowercaseString;
        BOOL https = [scheme isEqualToString: @"https"] && url.host.length > 0;
        // like Pi-hole, local list files are allowed too (read by the daemon as root)
        BOOL file = [scheme isEqualToString: @"file"] && url.path.length > 1 && url.path.isAbsolutePath;
        if (!https && !file) {
            if (error) *error = SCPermanentError(@"List sources must be https:// URLs or local file:// paths");
            return nil;
        }
        [out addObject: url.absoluteString];
    }
    return out;
}

static void SCAddUnique(NSMutableArray* array, NSArray* items) {
    for (id item in items) if (![array containsObject: item]) [array addObject: item];
}

- (BOOL)applyChanges:(NSDictionary*)changes error:(NSError**)error {
    // validate everything first, so a bad request changes nothing
    NSArray* addSources = SCValidSourceURLs(changes[SCPermanentChangeAddSources], error);      if (!addSources) return NO;
    NSArray* removeSources = SCValidSourceURLs(changes[SCPermanentChangeRemoveSources], error); if (!removeSources) return NO;
    NSArray* addDomains = SCNormalizedDomains(changes[SCPermanentChangeAddDomains], error);      if (!addDomains) return NO;
    NSArray* removeDomains = SCNormalizedDomains(changes[SCPermanentChangeRemoveDomains], error); if (!removeDomains) return NO;
    NSArray* addProtected = SCNormalizedDomains(changes[SCPermanentChangeAddProtected], error);  if (!addProtected) return NO;
    NSArray* removeProtected = SCNormalizedDomains(changes[SCPermanentChangeRemoveProtected], error); if (!removeProtected) return NO;
    NSArray* trialRemoveSources = SCValidSourceURLs(changes[SC_PERMANENT_CHANGE_TRIAL_REMOVE_SOURCES], error); if (!trialRemoveSources) return NO;
    NSArray* trialRemoveDomains = SCNormalizedDomains(changes[SC_PERMANENT_CHANGE_TRIAL_REMOVE_DOMAINS], error); if (!trialRemoveDomains) return NO;
    NSArray* commitSources = SCValidSourceURLs(changes[SC_PERMANENT_CHANGE_COMMIT_SOURCES], error); if (!commitSources) return NO;
    NSArray* commitDomains = SCNormalizedDomains(changes[SC_PERMANENT_CHANGE_COMMIT_DOMAINS], error); if (!commitDomains) return NO;

    // removal without the challenge only while still on trial: checked here, in the daemon
    for (NSString* url in trialRemoveSources) {
        NSDictionary* src = [self sourceWithURL: url];
        if (src == nil || [self trialEndForSource: src] == nil) {
            if (error) *error = SCPermanentError(@"That list's 24-hour trial is over. Remove it from Settings > Advanced > Permanent block exceptions.");
            return NO;
        }
    }
    for (NSString* d in trialRemoveDomains) {
        if ([self trialEndForDomain: d] == nil) {
            if (error) *error = SCPermanentError(@"That domain's 24-hour trial is over. Unblock it from Settings > Advanced > Permanent block exceptions.");
            return NO;
        }
    }

    id relay = changes[SC_PERMANENT_CHANGE_BLOCK_PRIVATE_RELAY];
    if ([relay isKindOfClass: NSNumber.class]) self.state[@"blockPrivateRelay"] = @([relay boolValue]);

    if ([changes[SCPermanentChangeEnable] boolValue] && !self.enabled) {
        self.state[@"enabled"] = @YES;
        self.state[@"enabledAt"] = [NSDate date];
        NSLog(@"INFO: Permanent block turned on");
    }

    NSMutableArray* sources = self.state[@"sources"];
    for (NSString* url in addSources) {
        if ([[sources valueForKey: @"url"] containsObject: url]) continue;
        [sources addObject: [@{@"url": url, @"addedAt": [NSDate date]} mutableCopy]];
    }
    for (NSString* url in trialRemoveSources) {
        NSIndexSet* idx = [sources indexesOfObjectsPassingTest:^BOOL(NSDictionary* s, NSUInteger i, BOOL* stop) { return [s[@"url"] isEqualToString: url]; }];
        [sources removeObjectsAtIndexes: idx];
        [NSFileManager.defaultManager removeItemAtPath: [SCPermanentBlock cachePathForURL: url] error: nil];
        [self.sourceSets removeObjectForKey: url];
    }
    for (NSString* url in commitSources) {
        NSMutableDictionary* src = (NSMutableDictionary*)[self sourceWithURL: url];
        if (src) src[@"committedAt"] = [NSDate date];
    }
    for (NSString* url in removeSources) {
        NSIndexSet* idx = [sources indexesOfObjectsPassingTest:^BOOL(NSDictionary* s, NSUInteger i, BOOL* stop) { return [s[@"url"] isEqualToString: url]; }];
        if (idx.count == 0) continue;
        [sources removeObjectsAtIndexes: idx];
        [NSFileManager.defaultManager removeItemAtPath: [SCPermanentBlock cachePathForURL: url] error: nil];
        [self.sourceSets removeObjectForKey: url];
    }

    NSMutableArray* manual = self.state[@"manualDomains"];
    NSMutableArray* removed = self.state[@"removedDomains"];
    // adding a domain by hand undoes an earlier removal of it; it starts its trial
    [removed removeObjectsInArray: addDomains];
    NSMutableDictionary* addedAt = self.state[@"manualAddedAt"];
    for (NSString* d in addDomains) if (![manual containsObject: d]) addedAt[d] = [NSDate date];
    SCAddUnique(manual, addDomains);
    // a domain removed during its trial simply goes away (no lasting exception: a list
    // that contains it still blocks it)
    [manual removeObjectsInArray: trialRemoveDomains];
    [addedAt removeObjectsForKeys: trialRemoveDomains];
    [addedAt removeObjectsForKeys: commitDomains];   // committed: trial over
    // removing: drop it from the manual list, and keep it unblocked even if a list contains it
    [manual removeObjectsInArray: removeDomains];
    [self.state[@"manualAddedAt"] removeObjectsForKeys: removeDomains];
    SCAddUnique(removed, removeDomains);

    NSMutableArray* protectedDomains = self.state[@"protectedDomains"];
    SCAddUnique(protectedDomains, addProtected);
    [protectedDomains removeObjectsInArray: removeProtected];

    // counts only in the log
    NSLog(@"INFO: Permanent block updated: +%lu/-%lu sources, +%lu/-%lu domains, +%lu/-%lu protected, trial-removed %lu sources / %lu domains, committed %lu / %lu",
          (unsigned long)addSources.count, (unsigned long)removeSources.count, (unsigned long)addDomains.count,
          (unsigned long)removeDomains.count, (unsigned long)addProtected.count, (unsigned long)removeProtected.count,
          (unsigned long)trialRemoveSources.count, (unsigned long)trialRemoveDomains.count, (unsigned long)commitSources.count, (unsigned long)commitDomains.count);
    return [self save];
}

#pragma mark - Domain sets

- (NSArray<NSString*>*)blockedDomains {
    if (!self.enabled) return @[];
    NSMutableArray* domains = [NSMutableArray arrayWithArray: self.state[@"manualDomains"]];
    for (NSDictionary* source in self.state[@"sources"]) {
        NSString* cached = [NSString stringWithContentsOfFile: [SCPermanentBlock cachePathForURL: source[@"url"]] encoding: NSUTF8StringEncoding error: nil];
        if (cached.length == 0) continue;
        [domains addObjectsFromArray: [cached componentsSeparatedByString: @"\n"]];
    }
    [domains removeObject: @""];
    return domains;
}

- (NSArray<NSString*>*)allowedDomains {
    NSMutableArray* allowed = [NSMutableArray arrayWithArray: SCBuiltInProtectedDomains()];
    [allowed addObjectsFromArray: self.state[@"protectedDomains"]];
    [allowed addObjectsFromArray: self.state[@"removedDomains"]];
    for (NSDictionary* source in self.state[@"sources"]) {
        NSString* host = [SCBlocklistParser normalizedDomain: [NSURL URLWithString: source[@"url"]].host ?: @""];
        if (host) [allowed addObject: host];
    }
    return allowed;
}

- (nullable NSDictionary*)sourceWithURL:(NSString*)url {
    for (NSDictionary* s in self.state[@"sources"]) if ([s[@"url"] isEqualToString: url]) return s;
    return nil;
}

// nil = not (or no longer) on trial
- (nullable NSDate*)trialEndForSource:(NSDictionary*)source {
    if (source[@"committedAt"] != nil || source[@"addedAt"] == nil) return nil;
    NSDate* end = [source[@"addedAt"] dateByAddingTimeInterval: SC_PERMANENT_TRIAL_SECONDS];
    return [end timeIntervalSinceNow] > 0 ? end : nil;
}

- (nullable NSDate*)trialEndForDomain:(NSString*)domain {
    NSDate* added = self.state[@"manualAddedAt"][domain];
    if (added == nil || ![self.state[@"manualDomains"] containsObject: domain]) return nil;
    NSDate* end = [added dateByAddingTimeInterval: SC_PERMANENT_TRIAL_SECONDS];
    return [end timeIntervalSinceNow] > 0 ? end : nil;
}

- (NSArray<NSDictionary*>*)manualDomainEntries {
    NSMutableArray* out = [NSMutableArray array];
    for (NSString* d in [self manualDomains]) {
        NSDate* end = [self trialEndForDomain: d];
        [out addObject: end ? @{@"domain": d, @"trialEndsAt": end} : @{@"domain": d}];
    }
    return out;
}

- (NSDictionary*)checkHostname:(NSString*)hostname {
    NSString* host = [SCBlocklistParser normalizedDomain: hostname];
    if (host == nil) return @{@"verdict": @"invalid"};
    SCDomainSet* removed = [[SCDomainSet alloc] initWithDomains: self.state[@"removedDomains"]];
    if ([removed matchesHostname: host]) return @{@"verdict": @"allowed", @"by": @"removed"};
    if ([[[SCDomainSet alloc] initWithDomains: [self allowedDomains]] matchesHostname: host]) return @{@"verdict": @"allowed", @"by": @"protected"};
    if (!self.enabled) return @{@"verdict": @"notBlocked"};
    if ([[[SCDomainSet alloc] initWithDomains: self.state[@"manualDomains"]] matchesHostname: host]) return @{@"verdict": @"blocked", @"by": @"your domains"};
    for (NSDictionary* source in self.state[@"sources"]) {
        NSString* url = source[@"url"];
        SCDomainSet* set = self.sourceSets[url];
        if (set == nil) {
            NSString* cached = [NSString stringWithContentsOfFile: [SCPermanentBlock cachePathForURL: url] encoding: NSUTF8StringEncoding error: nil];
            set = [[SCDomainSet alloc] initWithDomains: [cached componentsSeparatedByString: @"\n"] ?: @[]];
            self.sourceSets[url] = set;
        }
        if ([set matchesHostname: host]) return @{@"verdict": @"blocked", @"by": url};
    }
    return @{@"verdict": @"notBlocked"};
}

- (NSArray<NSString*>*)manualDomains {
    return [[self.state[@"manualDomains"] copy] sortedArrayUsingSelector: @selector(compare:)];
}

- (NSDictionary*)status {
    NSMutableArray* sources = [NSMutableArray array];
    for (NSDictionary* s in self.state[@"sources"]) {
        NSMutableDictionary* entry = [NSMutableDictionary dictionaryWithDictionary: @{@"url": s[@"url"]}];
        for (NSString* key in @[@"lastSuccess", @"lastAttempt", @"count", @"lastError"]) {
            if (s[key]) entry[key] = s[key];
        }
        NSDate* trialEnd = [self trialEndForSource: s];
        if (trialEnd) entry[@"trialEndsAt"] = trialEnd;
        [sources addObject: entry];
    }
    NSMutableDictionary* status = [@{
        @"enabled": @(self.enabled),
        @"blockPrivateRelay": @(self.blockPrivateRelay),
        @"sources": sources,
        @"manualCount": @([self.state[@"manualDomains"] count]),
        @"manualOnTrialCount": @([[self manualDomainEntries] filteredArrayUsingPredicate: [NSPredicate predicateWithFormat: @"trialEndsAt != nil"]].count),
        @"removedCount": @([self.state[@"removedDomains"] count]),
        @"protectedCount": @([self.state[@"protectedDomains"] count]),
        @"blockedCount": @([self blockedDomains].count),
    } mutableCopy];
    if (self.state[@"enabledAt"]) status[@"enabledAt"] = self.state[@"enabledAt"];
    return status;
}

#pragma mark - Updates

+ (nullable NSString*)rejectionReasonForNewCount:(NSUInteger)newCount previousCount:(NSUInteger)previousCount validRatio:(double)validRatio {
    if (newCount == 0) return @"the list has no valid entries";
    if (validRatio < 0.9) return @"less than 90% of its lines are valid";
    if (previousCount >= 100 && newCount < previousCount / 2) return @"it shrank to less than half of the previous copy";
    if (previousCount >= 1000 && newCount > previousCount * 4) return @"it grew to more than 4 times the previous copy";
    return nil;
}

- (BOOL)sourceIsDue:(NSDictionary*)source now:(NSDate*)now {
    NSDate* lastSuccess = source[@"lastSuccess"];
    NSDate* lastAttempt = source[@"lastAttempt"];
    if (lastSuccess == nil) {
        return lastAttempt == nil || [now timeIntervalSinceDate: lastAttempt] > kRetryAfterFailure;
    }
    NSTimeInterval jitter = [source[@"jitter"] doubleValue];
    if ([now timeIntervalSinceDate: lastSuccess] > kUpdateInterval + jitter) {
        return lastAttempt == nil || [lastAttempt compare: lastSuccess] != NSOrderedDescending
            || [now timeIntervalSinceDate: lastAttempt] > kRetryAfterFailure;
    }
    return NO;
}

- (void)updateSourcesForce:(BOOL)force completion:(void(^)(BOOL changed))completion {
    if (self.updateInProgress || !self.enabled) { completion(NO); return; }
    NSDate* now = [NSDate date];
    NSMutableArray* due = [NSMutableArray array];
    for (NSDictionary* source in self.state[@"sources"]) {
        if (force || [self sourceIsDue: source now: now]) [due addObject: [source[@"url"] copy]];
    }
    if (due.count == 0) { completion(NO); return; }
    self.updateInProgress = YES;

    [NSFileManager.defaultManager createDirectoryAtPath: SC_PERMANENT_LISTS_DIR withIntermediateDirectories: YES
                                             attributes: @{NSFilePosixPermissions: @0700, NSFileOwnerAccountID: @0} error: nil];

    NSURLSessionConfiguration* config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.timeoutIntervalForRequest = 60;
    config.timeoutIntervalForResource = 300;
    NSURLSession* session = [NSURLSession sessionWithConfiguration: config];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableDictionary<NSString*, NSDictionary*>* results = [NSMutableDictionary dictionary];
        for (NSString* url in due) {
            NSURL* u = [NSURL URLWithString: url];
            if (u.isFileURL) {
                NSDictionary* attrs = [NSFileManager.defaultManager attributesOfItemAtPath: u.path error: nil];
                NSData* data = [attrs fileSize] <= kMaxListBytes ? [NSData dataWithContentsOfFile: u.path] : nil;
                results[url] = data.length ? @{@"data": data}
                                           : @{@"error": attrs == nil ? @"the file doesn't exist" : @"the file is empty or larger than 64 MB"};
                continue;
            }
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block NSData* body = nil;
            __block NSString* failure = nil;
            [[session dataTaskWithURL: [NSURL URLWithString: url] completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
                NSInteger code = [response isKindOfClass: NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)response).statusCode : 0;
                if (error) failure = error.localizedDescription;
                else if (code != 200) failure = [NSString stringWithFormat: @"HTTP status %ld", (long)code];
                else if (data.length == 0) failure = @"the download was empty";
                else if (data.length > kMaxListBytes) failure = @"the list is larger than 64 MB";
                else body = data;
                dispatch_semaphore_signal(done);
            }] resume];
            dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
            results[url] = body ? @{@"data": body} : @{@"error": failure ?: @"unknown error"};
        }
        [session finishTasksAndInvalidate];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL changed = [self applyDownloads: results];
            self.updateInProgress = NO;
            completion(changed);
        });
    });
}

// Validates each download and replaces the cached copy when it passes.
- (BOOL)applyDownloads:(NSDictionary<NSString*, NSDictionary*>*)results {
    BOOL changed = NO;
    NSDate* now = [NSDate date];
    for (NSMutableDictionary* source in self.state[@"sources"]) {
        NSDictionary* result = results[source[@"url"]];
        if (result == nil) continue;
        source[@"lastAttempt"] = now;
        if (source[@"jitter"] == nil) source[@"jitter"] = @(arc4random_uniform((uint32_t)kMaxJitter));

        NSString* reason = result[@"error"];
        NSData* data = result[@"data"];
        SCBlocklistParseResult* parsed = nil;
        if (reason == nil) {
            NSString* sha = [SCPermanentBlock sha256OfData: data];
            if ([sha isEqualToString: source[@"sha256"]]) {
                source[@"lastSuccess"] = now;      // unchanged upstream: nothing to do
                [source removeObjectForKey: @"lastError"];
                continue;
            }
            parsed = [SCBlocklistParser parseData: data];
            reason = [SCPermanentBlock rejectionReasonForNewCount: parsed.domains.count
                                                    previousCount: [source[@"count"] unsignedIntegerValue]
                                                       validRatio: parsed.validRatio];
            if (reason == nil) {
                NSString* contents = [[parsed.domains componentsJoinedByString: @"\n"] stringByAppendingString: @"\n"];
                NSError* err;
                if ([contents writeToFile: [SCPermanentBlock cachePathForURL: source[@"url"]] atomically: YES encoding: NSUTF8StringEncoding error: &err]) {
                    source[@"sha256"] = sha;
                    source[@"count"] = @(parsed.domains.count);
                    source[@"lastSuccess"] = now;
                    [source removeObjectForKey: @"lastError"];
                    changed = YES;
                    [self.sourceSets removeObjectForKey: source[@"url"]];
                    NSLog(@"INFO: Blocklist source updated: %lu domains", (unsigned long)parsed.domains.count);
                    continue;
                }
                reason = [NSString stringWithFormat: @"could not be saved (%@)", err.localizedDescription];
            }
        }
        source[@"lastError"] = reason;
        NSLog(@"WARNING: Blocklist source update rejected, keeping the previous copy: %@", reason);
    }
    [self save];
    return changed;
}

@end
