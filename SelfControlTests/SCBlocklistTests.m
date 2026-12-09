//
//  SCBlocklistTests.m
//  SelfControlTests
//
//  Fixture lists only; every domain here is made up (example.* / test.*).
//

#import <XCTest/XCTest.h>
#import "SCBlocklistParser.h"
#import "SCDomainSet.h"

@interface SCBlocklistTests : XCTestCase
@end

@implementation SCBlocklistTests

#pragma mark - Parser

- (void)testHostsFormat {
    NSString* list = @"# a comment\n"
                     @"127.0.0.1 localhost\n"
                     @"::1 localhost ip6-localhost\n"
                     @"0.0.0.0 0.0.0.0\n"
                     @"0.0.0.0 ads.example.com\n"
                     @"0.0.0.0\tTracker.Example.NET.   # trailing comment\n"
                     @"127.0.0.1 one.example.org two.example.org\n"
                     @":: six.example.com\n"
                     @"\n";
    SCBlocklistParseResult* r = [SCBlocklistParser parseString: list];
    XCTAssertEqualObjects(r.domains, (@[@"ads.example.com", @"one.example.org", @"six.example.com",
                                        @"tracker.example.net", @"two.example.org"]));
    XCTAssertEqual(r.validLines, 4u);
    XCTAssertEqual(r.invalidLines, 0u);
}

- (void)testPlainDomainsAndWildcards {
    NSString* list = @"example.com\n*.example.org\nWWW.Example.Net.\n";
    SCBlocklistParseResult* r = [SCBlocklistParser parseString: list];
    XCTAssertEqualObjects(r.domains, (@[@"example.com", @"example.org", @"www.example.net"]));
    XCTAssertEqual(r.invalidLines, 0u);
}

- (void)testAdblockFormat {
    NSString* list = @"[Adblock Plus 2.0]\n"
                     @"! Title: test list\n"
                     @"||blocked.example.com^\n"
                     @"||path.example.com/ads^\n"          // path: not a whole-domain rule
                     @"||opt.example.com^$third-party\n"   // options: not a whole-domain rule
                     @"@@||allowed.example.com^\n";        // exception
    SCBlocklistParseResult* r = [SCBlocklistParser parseString: list];
    XCTAssertEqualObjects(r.domains, (@[@"blocked.example.com"]));
    XCTAssertEqual(r.validLines, 1u);
    XCTAssertEqual(r.invalidLines, 3u);
    XCTAssertEqual(r.ignoredLines, 2u);
}

- (void)testRejectsInvalidEntries {
    for (NSString* bad in @[@"localhost", @"com", @"192.168.1.1", @"::1", @"-bad.example.com",
                            @"bad-.example.com", @"exa mple.com", @"ex*ample.com", @"example.123",
                            @"bücher.example", @"a..example.com", @""]) {
        XCTAssertNil([SCBlocklistParser normalizedDomain: bad], @"should reject %@", bad);
    }
    XCTAssertEqualObjects([SCBlocklistParser normalizedDomain: @"xn--bcher-kva.example"], @"xn--bcher-kva.example");
    XCTAssertEqualObjects([SCBlocklistParser normalizedDomain: @"_dmarc.example.com"], @"_dmarc.example.com");
}

- (void)testValidRatio {
    SCBlocklistParseResult* r = [SCBlocklistParser parseString: @"example.com\nnot a domain at all\n# c\n"];
    XCTAssertEqual(r.validLines, 1u);
    XCTAssertEqual(r.invalidLines, 1u);
    XCTAssertEqualWithAccuracy(r.validRatio, 0.5, 0.0001);
    XCTAssertEqualWithAccuracy([SCBlocklistParser parseString: @"# only comments\n"].validRatio, 1.0, 0.0001);
}

- (void)testDuplicatesAreMerged {
    SCBlocklistParseResult* r = [SCBlocklistParser parseString: @"example.com\n0.0.0.0 EXAMPLE.com\n||example.com^\n"];
    XCTAssertEqualObjects(r.domains, @[@"example.com"]);
    XCTAssertEqual(r.validLines, 3u);
}

#pragma mark - Domain set

- (void)testWildcardSubdomainMatching {
    SCDomainSet* set = [[SCDomainSet alloc] initWithDomains: @[@"example.com", @"only.example.org"]];
    XCTAssertEqual(set.count, 2u);

    XCTAssertTrue([set matchesHostname: @"example.com"]);
    XCTAssertTrue([set matchesHostname: @"www.example.com"]);
    XCTAssertTrue([set matchesHostname: @"zz9q7xk2.deep.sub.example.com"]);   // any subdomain
    XCTAssertTrue([set matchesHostname: @"EXAMPLE.COM."]);                    // case, trailing dot

    XCTAssertFalse([set matchesHostname: @"notexample.com"]);                 // not a parent match
    XCTAssertFalse([set matchesHostname: @"example.com.evil.test"]);
    XCTAssertFalse([set matchesHostname: @"com"]);

    XCTAssertTrue([set matchesHostname: @"a.only.example.org"]);
    XCTAssertFalse([set matchesHostname: @"example.org"]);                   // parent of a listed name isn't blocked
    XCTAssertFalse([set matchesHostname: @"other.example.org"]);

    XCTAssertTrue([set containsDomain: @"example.com"]);
    XCTAssertFalse([set containsDomain: @"www.example.com"]);
}

- (void)testEmptyAndDuplicates {
    XCTAssertFalse([[SCDomainSet emptySet] matchesHostname: @"example.com"]);
    SCDomainSet* set = [[SCDomainSet alloc] initWithDomains: @[@"example.com", @"example.com", @"example.net"]];
    XCTAssertEqual(set.count, 2u);
}

- (void)testMillionEntriesStayFast {
    NSMutableArray* domains = [NSMutableArray arrayWithCapacity: 1000000];
    for (NSUInteger i = 0; i < 1000000; i++) {
        [domains addObject: [NSString stringWithFormat: @"host%lu.example%lu.test", (unsigned long)i, (unsigned long)(i % 977)]];
    }
    SCDomainSet* set = [[SCDomainSet alloc] initWithDomains: domains];
    XCTAssertEqual(set.count, 1000000u);

    const char* hit = "deep.sub.host123456.example354.test";   // 123456 % 977 == 354
    const char* miss = "deep.sub.nothere.example365.test";
    NSDate* start = [NSDate date];
    for (int i = 0; i < 100000; i++) {
        XCTAssertTrue([set matchesHostnameBytes: hit length: strlen(hit)]);
        XCTAssertFalse([set matchesHostnameBytes: miss length: strlen(miss)]);
    }
    NSTimeInterval perLookup = [[NSDate date] timeIntervalSinceDate: start] / 200000.0;
    NSLog(@"SCDomainSet: %.2f microseconds per lookup with 1M entries", perLookup * 1e6);
    XCTAssertLessThan(perLookup, 50e-6);   // generous bound; typically well under 1 microsecond
}

@end
