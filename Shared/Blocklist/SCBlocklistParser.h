//
//  SCBlocklistParser.h
//  SelfControl
//
//  Parses blocklist files in the formats Pi-hole's "gravity" accepts:
//    - hosts format:   0.0.0.0 domain.example   (also 127.0.0.1, ::, ::1; several names per line)
//    - plain domains:  domain.example
//    - AdBlock-style:  ||domain.example^
//  Comments ("#", "!", "[Adblock ...]") and blank lines are skipped. Anything else that
//  doesn't parse to a valid domain is counted as invalid and skipped.
//
//  A listed domain also covers its subdomains (see SCDomainSet), so a leading "*." is
//  dropped rather than rejected.
//
//  Privacy: never log the parsed domains.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCBlocklistParseResult : NSObject

// Unique, normalized (lowercase, no trailing dot) domains, sorted.
@property (nonatomic, readonly) NSArray<NSString*>* domains;
// Lines that produced at least one valid domain.
@property (nonatomic, readonly) NSUInteger validLines;
// Lines that were not comments or blank but didn't produce a valid domain.
@property (nonatomic, readonly) NSUInteger invalidLines;
// Comment and blank lines.
@property (nonatomic, readonly) NSUInteger ignoredLines;

// validLines / (validLines + invalidLines); 1.0 for a list with no entries at all.
@property (nonatomic, readonly) double validRatio;

@end

@interface SCBlocklistParser : NSObject

+ (SCBlocklistParseResult*)parseData:(NSData*)data;
+ (SCBlocklistParseResult*)parseString:(NSString*)string;

// Lowercases and validates one hostname. Returns nil for anything that isn't a valid
// domain name with at least two labels (IP addresses, "localhost", bad characters, ...).
+ (nullable NSString*)normalizedDomain:(NSString*)string;

@end

NS_ASSUME_NONNULL_END
