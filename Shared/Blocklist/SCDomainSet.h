//
//  SCDomainSet.h
//  SelfControl
//
//  An immutable set of domains that matches a hostname against the set *and every parent
//  domain*: if "site.example" is in the set, "a.b.site.example" matches too. This is what
//  lets a block cover wildcard subdomains, which /etc/hosts can't do.
//
//  Built for large subscribed lists (millions of entries): each domain is stored as a
//  64-bit FNV-1a hash in a sorted C array (8 bytes per domain), and a lookup is one binary
//  search per label of the queried name. A false match needs a 64-bit hash collision
//  (about 1 in 10^13 per lookup with a million entries).
//
//  Thread-safe after creation (it never changes; build a new one to update).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCDomainSet : NSObject

// Domains must already be normalized (see +[SCBlocklistParser normalizedDomain:]).
- (instancetype)initWithDomains:(id<NSFastEnumeration>)domains;
+ (instancetype)emptySet;

@property (nonatomic, readonly) NSUInteger count;

// YES if `domain` itself is in the set.
- (BOOL)containsDomain:(NSString*)domain;

// YES if `hostname` or any of its parent domains is in the set. Case-insensitive; a
// trailing dot is ignored.
- (BOOL)matchesHostname:(NSString*)hostname;

// Same, on raw ASCII bytes (no allocation), for the DNS filter's hot path.
- (BOOL)matchesHostnameBytes:(const char*)name length:(size_t)length;

// Exposed for tests.
+ (uint64_t)hashOfBytes:(const char*)bytes length:(size_t)length;

@end

NS_ASSUME_NONNULL_END
