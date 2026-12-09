//
//  SCPermanentBlockTests.m
//  SelfControlTests
//
//  Validation rules for downloaded blocklist updates (no files or network touched).
//

#import <XCTest/XCTest.h>
#import "SCPermanentBlock.h"

@interface SCPermanentBlockTests : XCTestCase
@end

@implementation SCPermanentBlockTests

- (void)testAcceptsNormalUpdates {
    XCTAssertNil([SCPermanentBlock rejectionReasonForNewCount: 100 previousCount: 0 validRatio: 1.0]);
    XCTAssertNil([SCPermanentBlock rejectionReasonForNewCount: 105000 previousCount: 100000 validRatio: 0.97]);
    XCTAssertNil([SCPermanentBlock rejectionReasonForNewCount: 60 previousCount: 100 validRatio: 0.95]);
    // small lists may change a lot
    XCTAssertNil([SCPermanentBlock rejectionReasonForNewCount: 2 previousCount: 50 validRatio: 1.0]);
    XCTAssertNil([SCPermanentBlock rejectionReasonForNewCount: 5000 previousCount: 500 validRatio: 1.0]);
}

- (void)testRejectsSuspiciousUpdates {
    XCTAssertNotNil([SCPermanentBlock rejectionReasonForNewCount: 0 previousCount: 0 validRatio: 1.0]);     // empty
    XCTAssertNotNil([SCPermanentBlock rejectionReasonForNewCount: 800 previousCount: 0 validRatio: 0.5]);   // mostly garbage
    XCTAssertNotNil([SCPermanentBlock rejectionReasonForNewCount: 40 previousCount: 100 validRatio: 1.0]);  // shrank below half
    XCTAssertNotNil([SCPermanentBlock rejectionReasonForNewCount: 5000 previousCount: 1000 validRatio: 1.0]); // grew more than 4x
}

@end
