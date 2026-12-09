//
//  SCDNSFirewall.h
//  selfcontrold
//
//  pf rules that stop apps from going around the local DNS filter by talking to a DNS
//  server directly: outgoing DNS (UDP/TCP 53) and DNS over TLS (853) is dropped for every
//  user except root. The filter runs as root and still reaches its upstream servers;
//  normal lookups go through mDNSResponder to 127.0.0.1 (loopback, not filtered).
//
//  Lives in its own anchor (SC_DNS_PF_ANCHOR_NAME) with its own pfctl reference token, so
//  it's independent of the timed block's anchor.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCDNSFirewall : NSObject

+ (BOOL)install;
+ (void)remove;
+ (BOOL)isInstalled;

@end

NS_ASSUME_NONNULL_END
