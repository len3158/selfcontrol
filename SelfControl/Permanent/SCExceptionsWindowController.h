//
//  SCExceptionsWindowController.h
//  SelfControl
//
//  The deliberately buried place for changes that weaken a permanent block
//  (Documentation/PermanentBlockDesign.md §7): unblocking a domain, unsubscribing a list,
//  protecting a domain. Reached only through Settings > Advanced, and every change goes
//  through SCChallengeSheet first. Domains are typed by the user; the window never lists
//  blocked domains.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCExceptionsWindowController : NSWindowController

+ (instancetype)sharedController;
- (void)showAndRefresh;

@end

NS_ASSUME_NONNULL_END
