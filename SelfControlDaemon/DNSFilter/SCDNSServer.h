//
//  SCDNSServer.h
//  selfcontrold
//
//  A minimal DNS server for the local filter (Documentation/PermanentBlockDesign.md §2).
//  Listens on 127.0.0.1 (UDP and TCP). For each query:
//    - if the name, or any parent domain, is blocked (and not allowed): answers A 0.0.0.0 /
//      AAAA :: (other record types: an empty answer), without contacting anyone;
//    - otherwise forwards the query unchanged to the upstream resolvers and relays the reply.
//
//  Privacy: queried names are never logged.
//

#import <Foundation/Foundation.h>
#import "SCDomainSet.h"

NS_ASSUME_NONNULL_BEGIN

@interface SCDNSServer : NSObject

// Swappable at any time (atomic); a new list applies to the next query.
@property (atomic, strong) SCDomainSet* blockedDomains;
@property (atomic, strong) SCDomainSet* allowedDomains;
// Blocked even when allowed (e.g. iCloud Private Relay's names under the protected icloud.com).
@property (atomic, strong) SCDomainSet* forcedDomains;
// IPv4/IPv6 address strings, tried in order. Must not include 127.0.0.1.
@property (atomic, copy) NSArray<NSString*>* upstreamServers;

@property (atomic, readonly) BOOL running;

- (BOOL)startOnPort:(uint16_t)port error:(NSError**)error;
- (void)stop;

// Builds the reply for a blocked query, or nil if `query` should be forwarded (not
// blocked, malformed, or not a single standard question). Exposed for unit tests.
- (nullable NSData*)blockedResponseForQuery:(NSData*)query;

@end

NS_ASSUME_NONNULL_END
