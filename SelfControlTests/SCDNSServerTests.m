//
//  SCDNSServerTests.m
//  SelfControlTests
//
//  Wire-format tests for the DNS filter's blocking decision. No sockets are opened.
//  Made-up domains only.
//

#import <XCTest/XCTest.h>
#import "SCDNSServer.h"
#import "SCDomainSet.h"

@interface SCDNSServerTests : XCTestCase
@property (nonatomic, strong) SCDNSServer* server;
@end

@implementation SCDNSServerTests

- (void)setUp {
    self.server = [SCDNSServer new];
    self.server.blockedDomains = [[SCDomainSet alloc] initWithDomains: @[@"example.com"]];
    self.server.allowedDomains = [[SCDomainSet alloc] initWithDomains: @[@"ok.example.com"]];
}

// A standard recursive query with one question (and an optional EDNS OPT record).
- (NSData*)queryFor:(NSString*)name type:(uint16_t)qtype edns:(BOOL)edns {
    NSMutableData* q = [NSMutableData data];
    uint8_t header[12] = { 0xBE, 0xEF, 0x01, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, edns ? 1 : 0 };
    [q appendBytes: header length: 12];
    for (NSString* label in [name componentsSeparatedByString: @"."]) {
        uint8_t l = (uint8_t)label.length;
        [q appendBytes: &l length: 1];
        [q appendData: [label dataUsingEncoding: NSASCIIStringEncoding]];
    }
    uint8_t tail[5] = { 0, (uint8_t)(qtype >> 8), (uint8_t)qtype, 0, 1 };
    [q appendBytes: tail length: 5];
    if (edns) {
        uint8_t opt[11] = { 0, 0, 41, 0x10, 0, 0, 0, 0, 0, 0, 0 };
        [q appendBytes: opt length: 11];
    }
    return q;
}

static uint16_t U16(NSData* d, NSUInteger off) {
    const uint8_t* b = d.bytes;
    return (uint16_t)((b[off] << 8) | b[off + 1]);
}

- (void)testBlockedAReturnsZeroAddress {
    NSData* q = [self queryFor: @"random-zz9.Sub.Example.com" type: 1 edns: YES];
    NSData* r = [self.server blockedResponseForQuery: q];
    XCTAssertNotNil(r);
    XCTAssertEqual(U16(r, 0), 0xBEEF);                // same ID
    XCTAssertEqual(U16(r, 2) & 0x8000, 0x8000);       // QR: a response
    XCTAssertEqual(U16(r, 2) & 0x0100, 0x0100);       // RD copied
    XCTAssertEqual(U16(r, 2) & 0x000F, 0);            // NOERROR
    XCTAssertEqual(U16(r, 4), 1);                     // QDCOUNT
    XCTAssertEqual(U16(r, 6), 1);                     // ANCOUNT
    XCTAssertEqual(U16(r, 10), 0);                    // EDNS dropped

    NSUInteger qEnd = q.length - 11;                  // question ends before the OPT record
    XCTAssertEqualObjects([r subdataWithRange: NSMakeRange(12, qEnd - 12)], [q subdataWithRange: NSMakeRange(12, qEnd - 12)]);
    XCTAssertEqual(U16(r, qEnd), 0xC00C);             // answer name points at the question
    XCTAssertEqual(U16(r, qEnd + 2), 1);              // type A
    XCTAssertEqual(U16(r, qEnd + 10), 4);             // RDLENGTH
    const uint8_t* b = r.bytes;
    XCTAssertEqual(b[qEnd + 12] | b[qEnd + 13] | b[qEnd + 14] | b[qEnd + 15], 0);   // 0.0.0.0
    XCTAssertEqual(r.length, qEnd + 16);
}

- (void)testBlockedAAAAReturnsUnspecifiedAddress {
    NSData* q = [self queryFor: @"example.com" type: 28 edns: NO];
    NSData* r = [self.server blockedResponseForQuery: q];
    XCTAssertNotNil(r);
    XCTAssertEqual(U16(r, 6), 1);
    XCTAssertEqual(r.length, q.length + 12 + 16);     // pointer, type, class, TTL, RDLENGTH, 16 zero bytes
}

- (void)testBlockedOtherTypesGetAnEmptyAnswer {
    for (NSNumber* type in @[@65, @16, @15]) {        // HTTPS, TXT, MX
        NSData* r = [self.server blockedResponseForQuery: [self queryFor: @"www.example.com" type: type.unsignedShortValue edns: NO]];
        XCTAssertNotNil(r);
        XCTAssertEqual(U16(r, 6), 0, @"type %@", type);
    }
}

- (void)testNotBlockedIsForwarded {
    XCTAssertNil([self.server blockedResponseForQuery: [self queryFor: @"example.org" type: 1 edns: NO]]);
    XCTAssertNil([self.server blockedResponseForQuery: [self queryFor: @"notexample.com" type: 1 edns: NO]]);
    // allowed subdomain of a blocked domain
    XCTAssertNil([self.server blockedResponseForQuery: [self queryFor: @"ok.example.com" type: 1 edns: NO]]);
    XCTAssertNil([self.server blockedResponseForQuery: [self queryFor: @"a.ok.example.com" type: 1 edns: NO]]);
}

- (void)testMalformedQueriesAreNotAnswered {
    XCTAssertNil([self.server blockedResponseForQuery: [NSData dataWithBytes: "\x01\x02\x03" length: 3]]);

    NSMutableData* response = [[self queryFor: @"example.com" type: 1 edns: NO] mutableCopy];
    ((uint8_t*)response.mutableBytes)[2] |= 0x80;     // a response, not a query
    XCTAssertNil([self.server blockedResponseForQuery: response]);

    NSMutableData* truncated = [[self queryFor: @"example.com" type: 1 edns: NO] mutableCopy];
    truncated.length = truncated.length - 3;
    XCTAssertNil([self.server blockedResponseForQuery: truncated]);
}

@end
