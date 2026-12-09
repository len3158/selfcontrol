//
//  SCRollingTimeView.h
//  Heimdall
//
//  Shows a short string (the block countdown, e.g. "01:12:47") where each character that
//  changes rolls vertically like a mechanical "doomsday clock" counter: the old digit slides
//  down and away, the new one comes in from above. Unchanged characters stay still. With
//  "Reduce motion" on, digits simply crossfade.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCRollingTimeView : NSView

@property (nonatomic, copy) NSString* text;          // set to update (animates the changed characters)
@property (nonatomic, strong) NSFont* font;          // default: 52 pt monospaced-digit, medium
@property (nonatomic, strong) NSColor* textColor;    // default: labelColor

- (void)setText:(NSString*)text animated:(BOOL)animated;

@end

NS_ASSUME_NONNULL_END
