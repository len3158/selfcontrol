//
//  SCChallengeSheet.h
//  SelfControl
//
//  The friction in front of anything that weakens a permanent block
//  (Documentation/PermanentBlockDesign.md §7): a waiting period, then retyping a long
//  random code exactly. Paste is disabled, the code isn't selectable, and a new code is
//  generated every time, so it can't be done on impulse or automated by copy/paste.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCChallengeSheet : NSObject

// Shows the challenge as a sheet on `window`. `completion(YES)` only if the user waited
// and typed the code exactly; NO if they cancelled.
+ (void)runOnWindow:(NSWindow*)window
             action:(NSString*)actionDescription
         completion:(void(^)(BOOL passed))completion;

// Exposed for tests / tuning.
+ (NSString*)randomCodeOfLength:(NSUInteger)length;
@property (class, nonatomic) NSTimeInterval waitSeconds;   // default 30

@end

NS_ASSUME_NONNULL_END
