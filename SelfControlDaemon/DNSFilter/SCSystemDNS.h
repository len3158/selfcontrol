//
//  SCSystemDNS.h
//  selfcontrold
//
//  Points the Mac's DNS at the local filter (127.0.0.1) and puts it back afterwards.
//
//  Uses `networksetup -setdnsservers`, per network service. Before the first change, each
//  service's DNS servers are saved to SC_DNS_BACKUP_PATH (root-owned); `restore` puts them
//  back and deletes the backup. If the daemon dies while redirected, the next daemon start
//  calls `restoreIfNeeded` when no block is active, so the Mac is never left pointing at a
//  filter that isn't running.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCSystemDNS : NSObject

// Points every enabled network service at 127.0.0.1. Saves the previous servers first
// (services already in the backup keep their saved value). Returns NO on failure.
+ (BOOL)redirectToLocalFilter;

// YES if every enabled service currently uses only 127.0.0.1.
+ (BOOL)isRedirected;

// Restores the saved servers and deletes the backup. No-op without a backup.
+ (void)restore;
+ (BOOL)hasBackup;

// The resolvers to forward allowed queries to: the user's previous manual DNS servers, then
// the DHCP-provided ones, then a public fallback. Never 127.0.0.1.
+ (NSArray<NSString*>*)upstreamServers;

@end

NS_ASSUME_NONNULL_END
