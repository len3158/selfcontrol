//
//  SCBlocklistParser.m
//  SelfControl
//

#import "SCBlocklistParser.h"
#import <arpa/inet.h>

@interface SCBlocklistParseResult ()
@property (nonatomic, readwrite) NSArray<NSString*>* domains;
@property (nonatomic, readwrite) NSUInteger validLines;
@property (nonatomic, readwrite) NSUInteger invalidLines;
@property (nonatomic, readwrite) NSUInteger ignoredLines;
@end

@implementation SCBlocklistParseResult

- (double)validRatio {
    NSUInteger considered = self.validLines + self.invalidLines;
    if (considered == 0) return 1.0;
    return (double)self.validLines / (double)considered;
}

@end

@implementation SCBlocklistParser

// Names that hosts files list for local use; never treated as blocklist entries.
+ (NSSet<NSString*>*)localHostnames {
    static NSSet* names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = [NSSet setWithArray: @[@"localhost", @"localhost.localdomain", @"local", @"broadcasthost",
                                       @"ip6-localhost", @"ip6-loopback", @"ip6-localnet", @"ip6-mcastprefix",
                                       @"ip6-allnodes", @"ip6-allrouters", @"ip6-allhosts", @"0.0.0.0"]];
    });
    return names;
}

+ (BOOL)isIPAddress:(NSString*)s {
    struct in_addr a4;
    struct in6_addr a6;
    const char* c = s.UTF8String;
    if (c == NULL) return NO;
    return inet_pton(AF_INET, c, &a4) == 1 || inet_pton(AF_INET6, c, &a6) == 1;
}

+ (nullable NSString*)normalizedDomain:(NSString*)string {
    NSString* s = [string.lowercaseString stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([s hasPrefix: @"*."]) s = [s substringFromIndex: 2];
    while ([s hasSuffix: @"."]) s = [s substringToIndex: s.length - 1];

    if (s.length == 0 || s.length > 253) return nil;
    if ([[self localHostnames] containsObject: s]) return nil;
    if ([self isIPAddress: s]) return nil;

    NSArray<NSString*>* labels = [s componentsSeparatedByString: @"."];
    if (labels.count < 2) return nil;

    for (NSString* label in labels) {
        NSUInteger n = label.length;
        if (n == 0 || n > 63) return nil;
        for (NSUInteger i = 0; i < n; i++) {
            unichar ch = [label characterAtIndex: i];
            BOOL ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '-' || ch == '_';
            if (!ok) return nil;   // includes non-ASCII: lists use punycode (xn--...)
        }
        if ([label characterAtIndex: 0] == '-' || [label characterAtIndex: n - 1] == '-') return nil;
    }
    // the top-level label can't be all digits (that would be an IP-like string)
    NSString* tld = labels.lastObject;
    if ([tld rangeOfCharacterFromSet: [NSCharacterSet.decimalDigitCharacterSet invertedSet]].location == NSNotFound) return nil;

    return s;
}

+ (SCBlocklistParseResult*)parseData:(NSData*)data {
    NSString* text = [[NSString alloc] initWithData: data encoding: NSUTF8StringEncoding];
    if (text == nil) text = [[NSString alloc] initWithData: data encoding: NSISOLatin1StringEncoding];
    return [self parseString: text ?: @""];
}

+ (SCBlocklistParseResult*)parseString:(NSString*)string {
    NSMutableSet<NSString*>* domains = [NSMutableSet set];
    __block NSUInteger valid = 0, invalid = 0, ignored = 0;
    NSCharacterSet* ws = NSCharacterSet.whitespaceCharacterSet;

    [string enumerateLinesUsingBlock:^(NSString* rawLine, BOOL* stop) {
        NSString* line = [rawLine stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (line.length == 0 || [line hasPrefix: @"#"] || [line hasPrefix: @"!"] || [line hasPrefix: @"["]) {
            ignored++;
            return;
        }
        // strip a trailing comment
        NSRange hash = [line rangeOfString: @"#"];
        if (hash.location != NSNotFound) {
            line = [[line substringToIndex: hash.location] stringByTrimmingCharactersInSet: ws];
            if (line.length == 0) { ignored++; return; }
        }

        NSMutableArray<NSString*>* candidates = [NSMutableArray array];
        if ([line hasPrefix: @"@@"]) {
            // AdBlock exception rule: not a block
            invalid++;
            return;
        } else if ([line hasPrefix: @"||"]) {
            // AdBlock-style: only whole-domain rules "||domain^" are accepted (no paths, no $options)
            NSString* body = [line substringFromIndex: 2];
            if (![body hasSuffix: @"^"]) { invalid++; return; }
            [candidates addObject: [body substringToIndex: body.length - 1]];
        } else {
            NSArray<NSString*>* tokens = [[line componentsSeparatedByCharactersInSet: ws]
                                          filteredArrayUsingPredicate: [NSPredicate predicateWithFormat: @"length > 0"]];
            if (tokens.count == 0) { ignored++; return; }
            if ([self isIPAddress: tokens[0]]) {
                // hosts format: address followed by one or more names
                [candidates addObjectsFromArray: [tokens subarrayWithRange: NSMakeRange(1, tokens.count - 1)]];
            } else if (tokens.count == 1) {
                [candidates addObject: tokens[0]];
            } else {
                invalid++;
                return;
            }
        }

        BOOL any = NO;
        for (NSString* candidate in candidates) {
            NSString* d = [self normalizedDomain: candidate];
            if (d != nil) { [domains addObject: d]; any = YES; }
        }
        if (any) {
            valid++;
        } else if (candidates.count > 0 && [[self localHostnames] containsObject: [candidates[0] lowercaseString]]) {
            ignored++;   // "127.0.0.1 localhost" and friends: standard hosts-file boilerplate
        } else {
            invalid++;
        }
    }];

    SCBlocklistParseResult* result = [SCBlocklistParseResult new];
    result.domains = [domains.allObjects sortedArrayUsingSelector: @selector(compare:)];
    result.validLines = valid;
    result.invalidLines = invalid;
    result.ignoredLines = ignored;
    return result;
}

@end
