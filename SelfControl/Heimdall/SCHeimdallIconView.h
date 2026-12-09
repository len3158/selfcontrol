//
//  SCHeimdallIconView.h
//  Heimdall
//
//  The Heimdall mark, drawn with Core Animation layers so it can transform:
//  at rest it's a glass spade with a skull; "guarding" (a block is running) it's the
//  skull over an impossible (Penrose) triangle. The change is the app's one deliberate
//  animation: the spade turns away, the triangle turns in under the skull (about a
//  second), or a plain crossfade when "Reduce motion" is on.
//
//  Artwork coordinates match the design canvas (a 120 x 120 grid, y down).
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCHeimdallIconView : NSView

@property (nonatomic, readonly) BOOL guarding;
- (void)setGuarding:(BOOL)guarding animated:(BOOL)animated;

@end

NS_ASSUME_NONNULL_END
