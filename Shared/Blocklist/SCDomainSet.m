//
//  SCDomainSet.m
//  SelfControl
//

#import "SCDomainSet.h"

static int compareUInt64(const void* a, const void* b) {
    uint64_t x = *(const uint64_t*)a, y = *(const uint64_t*)b;
    return (x > y) - (x < y);
}

@implementation SCDomainSet {
    uint64_t* _hashes;   // sorted, unique
    NSUInteger _count;
}

+ (uint64_t)hashOfBytes:(const char*)bytes length:(size_t)length {
    // FNV-1a 64-bit over the lowercased bytes
    uint64_t h = 0xcbf29ce484222325ULL;
    for (size_t i = 0; i < length; i++) {
        unsigned char c = (unsigned char)bytes[i];
        if (c >= 'A' && c <= 'Z') c = (unsigned char)(c + ('a' - 'A'));
        h ^= c;
        h *= 0x100000001b3ULL;
    }
    return h;
}

+ (instancetype)emptySet {
    return [[self alloc] initWithDomains: @[]];
}

- (instancetype)initWithDomains:(id<NSFastEnumeration>)domains {
    if (!(self = [super init])) return nil;

    NSUInteger capacity = 0;
    for (__unused id d in domains) capacity++;
    _hashes = capacity ? malloc(capacity * sizeof(uint64_t)) : NULL;

    NSUInteger n = 0;
    for (NSString* domain in domains) {
        const char* c = domain.UTF8String;
        if (c == NULL) continue;
        size_t len = strlen(c);
        while (len > 0 && c[len - 1] == '.') len--;
        if (len == 0) continue;
        _hashes[n++] = [SCDomainSet hashOfBytes: c length: len];
    }
    if (n > 1) {
        qsort(_hashes, n, sizeof(uint64_t), compareUInt64);
        // dedupe in place
        NSUInteger w = 1;
        for (NSUInteger r = 1; r < n; r++) {
            if (_hashes[r] != _hashes[w - 1]) _hashes[w++] = _hashes[r];
        }
        n = w;
    }
    _count = n;
    return self;
}

- (void)dealloc {
    free(_hashes);
}

- (NSUInteger)count {
    return _count;
}

- (BOOL)containsHash:(uint64_t)h {
    if (_count == 0) return NO;
    NSUInteger lo = 0, hi = _count;
    while (lo < hi) {
        NSUInteger mid = lo + (hi - lo) / 2;
        uint64_t v = _hashes[mid];
        if (v == h) return YES;
        if (v < h) lo = mid + 1; else hi = mid;
    }
    return NO;
}

- (BOOL)containsDomain:(NSString*)domain {
    const char* c = domain.UTF8String;
    if (c == NULL) return NO;
    size_t len = strlen(c);
    while (len > 0 && c[len - 1] == '.') len--;
    return len > 0 && [self containsHash: [SCDomainSet hashOfBytes: c length: len]];
}

- (BOOL)matchesHostnameBytes:(const char*)name length:(size_t)length {
    while (length > 0 && name[length - 1] == '.') length--;
    if (length == 0 || _count == 0) return NO;

    // the name itself, then every suffix that starts after a '.'
    size_t start = 0;
    while (start < length) {
        if ([self containsHash: [SCDomainSet hashOfBytes: name + start length: length - start]]) return YES;
        const char* dot = memchr(name + start, '.', length - start);
        if (dot == NULL) break;
        start = (size_t)(dot - name) + 1;
    }
    return NO;
}

- (BOOL)matchesHostname:(NSString*)hostname {
    const char* c = hostname.UTF8String;
    if (c == NULL) return NO;
    return [self matchesHostnameBytes: c length: strlen(c)];
}

@end
