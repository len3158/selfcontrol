//
//  SCPermanentBlockWindowController.h
//  SelfControl
//
//  The "Permanent Block" window (functional version; the visual design comes with the
//  branding pass). Turning the block on needs a typed confirmation. Here you can add to the
//  block (lists, domains) and turn on the Private Relay option, which only make it
//  stronger. Everything that weakens it lives in the Exceptions window (Settings > Advanced)
//  behind the challenge. Never shows blocked domains: counts, list URLs and dates only.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCPermanentBlockWindowController : NSWindowController

+ (instancetype)sharedController;
- (void)showAndRefresh;

@end

NS_ASSUME_NONNULL_END
