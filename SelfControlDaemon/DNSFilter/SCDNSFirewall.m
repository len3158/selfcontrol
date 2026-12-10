//
//  SCDNSFirewall.m
//  selfcontrold
//

#import "SCDNSFirewall.h"
#import "PacketFilter.h"

static NSString* const kPfctl = @"/sbin/pfctl";
static NSString* const kPfConf = @"/etc/pf.conf";

// pf.conf lines, matched with their quotes so other anchors sharing the prefix never match
static NSString* const kAnchorLine = @"anchor \"" SC_BUNDLE_PREFIX_STR ".dns\"";
static NSString* const kLoadLine = @"load anchor \"" SC_BUNDLE_PREFIX_STR ".dns\" from \"/etc/pf.anchors/" SC_BUNDLE_PREFIX_STR ".dns\"";
static NSString* const kQuotedName = @"\"" SC_BUNDLE_PREFIX_STR ".dns\"";

@implementation SCDNSFirewall

+ (NSString*)rules {
    return @"# " SC_BUNDLE_PREFIX_STR " DNS filter: only root (the filter itself) may query DNS servers directly.\n"
            "# Everything else resolves through the system, which uses the filter on 127.0.0.1.\n"
            "# Not blocked: traffic forwarded for other devices (VMs, Internet Sharing: user unknown,\n"
            "# which != 0 would match) and mDNSResponder's DNS proxy that serves them. Neither can be\n"
            "# pointed at another DNS server without admin rights.\n"
            "pass out quick on ! lo0 proto { tcp udp } from any to any port { 53 853 } user unknown\n"
            "pass out quick on ! lo0 proto { tcp udp } from any to any port { 53 853 } user _mdnsresponder\n"
            "block drop out quick on ! lo0 proto { tcp udp } from any to any port { 53 853 } user != 0\n";
}

+ (nullable NSString*)pfctl:(NSArray<NSString*>*)args status:(int*)status {
    NSTask* task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath: kPfctl];
    task.arguments = args;
    NSPipe* pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    if (![task launchAndReturnError: nil]) return nil;
    NSData* out = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (status) *status = task.terminationStatus;
    return [[NSString alloc] initWithData: out encoding: NSUTF8StringEncoding];
}

+ (BOOL)isInstalled {
    NSString* conf = [NSString stringWithContentsOfFile: kPfConf encoding: NSUTF8StringEncoding error: nil];
    if ([conf rangeOfString: kQuotedName].location == NSNotFound) return NO;
    NSString* loaded = [self pfctl: @[@"-a", SC_DNS_PF_ANCHOR_NAME, @"-sr"] status: NULL];
    // rules loaded but pf disabled (e.g. after a reboot) means not enforced
    return [loaded rangeOfString: @"block drop out quick"].location != NSNotFound && [PacketFilter isEnabled];
}

+ (BOOL)install {
    NSError* err;
    if (![[self rules] writeToFile: SC_DNS_PF_ANCHOR_PATH atomically: YES encoding: NSUTF8StringEncoding error: &err]) {
        NSLog(@"ERROR: Could not write the DNS filter's pf anchor: %@", err);
        return NO;
    }

    NSMutableString* conf = [[NSString stringWithContentsOfFile: kPfConf encoding: NSUTF8StringEncoding error: nil] mutableCopy];
    if (conf == nil) return NO;
    if ([conf rangeOfString: kQuotedName].location == NSNotFound) {
        if (![conf hasSuffix: @"\n"]) [conf appendString: @"\n"];
        [conf appendFormat: @"%@\n%@\n", kAnchorLine, kLoadLine];
        if (![conf writeToFile: kPfConf atomically: YES encoding: NSUTF8StringEncoding error: &err]) {
            NSLog(@"ERROR: Could not update pf.conf for the DNS filter: %@", err);
            return NO;
        }
    }

    // Enable pf with our own reference token (released in -remove), and load the rules.
    // A token file from before a reboot is stale (pf starts disabled), so take a new one
    // whenever pf isn't enabled.
    BOOL haveToken = [NSFileManager.defaultManager fileExistsAtPath: SC_DNS_PF_TOKEN_PATH] && [PacketFilter isEnabled];
    int status = 0;
    NSString* out = [self pfctl: haveToken ? @[@"-f", kPfConf] : @[@"-E", @"-f", kPfConf] status: &status];
    if (!haveToken) {
        for (NSString* line in [out componentsSeparatedByString: @"\n"]) {
            if ([line hasPrefix: @"Token : "]) {
                [[line substringFromIndex: 8] writeToFile: SC_DNS_PF_TOKEN_PATH atomically: YES encoding: NSUTF8StringEncoding error: nil];
            }
        }
    }
    if (status != 0) NSLog(@"WARNING: pfctl returned %d while loading the DNS filter rules", status);
    return [self isInstalled];
}

+ (void)remove {
    [@"" writeToFile: SC_DNS_PF_ANCHOR_PATH atomically: YES encoding: NSUTF8StringEncoding error: nil];

    NSString* conf = [NSString stringWithContentsOfFile: kPfConf encoding: NSUTF8StringEncoding error: nil];
    if (conf != nil && [conf rangeOfString: kQuotedName].location != NSNotFound) {
        NSMutableArray* kept = [NSMutableArray array];
        for (NSString* line in [conf componentsSeparatedByString: @"\n"]) {
            if ([line rangeOfString: kQuotedName].location == NSNotFound) [kept addObject: line];
        }
        NSString* newConf = [[[kept componentsJoinedByString: @"\n"] stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceAndNewlineCharacterSet] stringByAppendingString: @"\n"];
        [newConf writeToFile: kPfConf atomically: YES encoding: NSUTF8StringEncoding error: nil];
    }

    NSString* token = [[NSString stringWithContentsOfFile: SC_DNS_PF_TOKEN_PATH encoding: NSUTF8StringEncoding error: nil]
                       stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (token.length > 0) {
        [self pfctl: @[@"-X", token, @"-f", kPfConf] status: NULL];
    } else {
        [self pfctl: @[@"-f", kPfConf] status: NULL];
    }
    [NSFileManager.defaultManager removeItemAtPath: SC_DNS_PF_TOKEN_PATH error: nil];
    [self pfctl: @[@"-a", SC_DNS_PF_ANCHOR_NAME, @"-F", @"rules"] status: NULL];
}

@end
