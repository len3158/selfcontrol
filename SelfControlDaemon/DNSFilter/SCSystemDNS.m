//
//  SCSystemDNS.m
//  selfcontrold
//

#import "SCSystemDNS.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <arpa/inet.h>

static NSString* const kNetworksetup = @"/usr/sbin/networksetup";
static NSString* const kLocalFilter = @"127.0.0.1";
// Used only when no other resolver is known (Quad9, then Cloudflare).
static NSArray<NSString*>* SCFallbackResolvers(void) { return @[@"9.9.9.9", @"1.1.1.1"]; }

@implementation SCSystemDNS

#pragma mark - networksetup

+ (nullable NSString*)run:(NSArray<NSString*>*)args {
    NSTask* task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath: kNetworksetup];
    task.arguments = args;
    NSPipe* pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    NSError* err;
    if (![task launchAndReturnError: &err]) {
        NSLog(@"ERROR: networksetup failed to launch: %@", err);
        return nil;
    }
    NSData* out = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus != 0) return nil;
    return [[NSString alloc] initWithData: out encoding: NSUTF8StringEncoding] ?: @"";
}

// Enabled network services (disabled ones are listed with a leading "*").
+ (NSArray<NSString*>*)services {
    NSString* out = [self run: @[@"-listallnetworkservices"]];
    NSMutableArray* services = [NSMutableArray array];
    NSArray* lines = [out componentsSeparatedByString: @"\n"];
    for (NSUInteger i = 1; i < lines.count; i++) {   // first line is an explanation
        NSString* line = [lines[i] stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceCharacterSet];
        if (line.length == 0 || [line hasPrefix: @"*"]) continue;
        [services addObject: line];
    }
    return services;
}

// Manually configured DNS servers of a service; empty array = none (DHCP / automatic).
+ (nullable NSArray<NSString*>*)serversForService:(NSString*)service {
    NSString* out = [self run: @[@"-getdnsservers", service]];
    if (out == nil) return nil;
    NSMutableArray* servers = [NSMutableArray array];
    for (NSString* line in [out componentsSeparatedByString: @"\n"]) {
        NSString* s = [line stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceCharacterSet];
        struct in_addr a4; struct in6_addr a6;
        if (inet_pton(AF_INET, s.UTF8String, &a4) == 1 || inet_pton(AF_INET6, s.UTF8String, &a6) == 1) {
            [servers addObject: s];
        }
    }
    return servers;
}

+ (BOOL)setServers:(NSArray<NSString*>*)servers forService:(NSString*)service {
    NSArray* args = [@[@"-setdnsservers", service] arrayByAddingObjectsFromArray: servers.count ? servers : @[@"Empty"]];
    return [self run: args] != nil;
}

#pragma mark - Backup

+ (BOOL)hasBackup {
    return [NSFileManager.defaultManager fileExistsAtPath: SC_DNS_BACKUP_PATH];
}

+ (NSMutableDictionary<NSString*, NSArray<NSString*>*>*)backup {
    NSDictionary* d = [NSDictionary dictionaryWithContentsOfFile: SC_DNS_BACKUP_PATH];
    return d ? [d mutableCopy] : [NSMutableDictionary dictionary];
}

+ (BOOL)writeBackup:(NSDictionary*)backup {
    NSError* err;
    NSData* data = [NSPropertyListSerialization dataWithPropertyList: backup format: NSPropertyListXMLFormat_v1_0 options: 0 error: &err];
    if (data == nil || ![data writeToFile: SC_DNS_BACKUP_PATH options: NSDataWritingAtomic error: &err]) {
        NSLog(@"ERROR: Could not save the DNS backup: %@", err);
        return NO;
    }
    [NSFileManager.defaultManager setAttributes: @{NSFilePosixPermissions: @0600, NSFileOwnerAccountID: @0} ofItemAtPath: SC_DNS_BACKUP_PATH error: nil];
    return YES;
}

#pragma mark - Public

+ (BOOL)redirectToLocalFilter {
    NSMutableDictionary* backup = [self backup];
    NSArray* services = [self services];
    if (services.count == 0) return NO;

    // save first, so a crash between the two steps can always be undone
    BOOL changed = NO;
    for (NSString* service in services) {
        if (backup[service] != nil) continue;
        NSArray* current = [self serversForService: service];
        if (current == nil) continue;
        if ([current isEqualToArray: @[kLocalFilter]]) current = @[];   // leftover from a crash: treat as automatic
        backup[service] = current;
        changed = YES;
    }
    if (changed && ![self writeBackup: backup]) return NO;

    BOOL ok = YES;
    for (NSString* service in services) {
        NSArray* current = [self serversForService: service];
        if ([current isEqualToArray: @[kLocalFilter]]) continue;
        ok = [self setServers: @[kLocalFilter] forService: service] && ok;
    }
    NSLog(@"INFO: System DNS pointed at the local filter (%lu services)", (unsigned long)services.count);
    return ok;
}

+ (BOOL)isRedirected {
    NSArray* services = [self services];
    if (services.count == 0) return NO;
    for (NSString* service in services) {
        if (![[self serversForService: service] isEqualToArray: @[kLocalFilter]]) return NO;
    }
    return YES;
}

+ (void)restore {
    if (![self hasBackup]) return;
    NSDictionary* backup = [self backup];
    for (NSString* service in [self services]) {
        NSArray* saved = backup[service] ?: @[];
        NSArray* current = [self serversForService: service];
        // only touch services we redirected; leave anything the user changed since alone
        if (current != nil && ![current isEqualToArray: @[kLocalFilter]]) continue;
        [self setServers: saved forService: service];
    }
    [NSFileManager.defaultManager removeItemAtPath: SC_DNS_BACKUP_PATH error: nil];
    NSLog(@"INFO: System DNS restored");
}

+ (NSArray<NSString*>*)upstreamServers {
    NSMutableOrderedSet<NSString*>* servers = [NSMutableOrderedSet orderedSet];

    // 1. servers the user had configured by hand
    for (NSArray* saved in [self backup].allValues) {
        [servers addObjectsFromArray: saved];
    }

    // 2. servers handed out by DHCP (option 6), which stay visible while DNS is overridden
    SCDynamicStoreRef store = SCDynamicStoreCreate(NULL, CFSTR("selfcontrold"), NULL, NULL);
    if (store != NULL) {
        CFDictionaryRef values = SCDynamicStoreCopyMultiple(store, NULL, (__bridge CFArrayRef)@[@"State:/Network/Service/.*/DHCP"]);
        for (NSDictionary* dhcp in [(__bridge NSDictionary*)values allValues]) {
            NSData* opt = dhcp[@"Option_6"];
            if (![opt isKindOfClass: NSData.class]) continue;
            const uint8_t* b = opt.bytes;
            for (NSUInteger i = 0; i + 4 <= opt.length; i += 4) {
                [servers addObject: [NSString stringWithFormat: @"%u.%u.%u.%u", b[i], b[i + 1], b[i + 2], b[i + 3]]];
            }
        }
        if (values) CFRelease(values);
        CFRelease(store);
    }

    [servers removeObject: kLocalFilter];
    [servers removeObject: @"::1"];
    if (servers.count == 0) [servers addObjectsFromArray: SCFallbackResolvers()];
    return servers.array;
}

@end
