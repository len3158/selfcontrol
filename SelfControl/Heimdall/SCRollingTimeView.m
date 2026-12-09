//
//  SCRollingTimeView.m
//  Heimdall
//

#import "SCRollingTimeView.h"
#import <QuartzCore/QuartzCore.h>

static const NSTimeInterval kRollDuration = 0.45;

@implementation SCRollingTimeView {
    NSMutableArray<CATextLayer*>* _slots;   // one visible layer per character
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame: frame])) return nil;
    self.wantsLayer = YES;
    self.layer.masksToBounds = YES;          // rolling digits disappear at the edges
    _slots = [NSMutableArray array];
    _font = [NSFont monospacedDigitSystemFontOfSize: 52 weight: NSFontWeightMedium];
    _textColor = NSColor.labelColor;
    _text = @"";
    return self;
}

- (BOOL)isFlipped { return YES; }

- (CGFloat)widthOfCharacter:(NSString*)c {
    return ceil([c sizeWithAttributes: @{NSFontAttributeName: self.font}].width);
}

- (CGFloat)lineHeight {
    return ceil(self.font.ascender - self.font.descender + 4);
}

- (NSSize)intrinsicContentSize {
    CGFloat w = 0;
    for (NSUInteger i = 0; i < self.text.length; i++) w += [self widthOfCharacter: [self.text substringWithRange: NSMakeRange(i, 1)]];
    return NSMakeSize(w, self.lineHeight);
}

- (CATextLayer*)layerForCharacter:(NSString*)c frame:(CGRect)frame {
    CATextLayer* l = [CATextLayer layer];
    l.string = c;
    l.font = (__bridge CFTypeRef)self.font;
    l.fontSize = self.font.pointSize;
    l.foregroundColor = [self.textColor CGColor];
    l.alignmentMode = kCAAlignmentCenter;
    l.contentsScale = self.window.backingScaleFactor ?: NSScreen.mainScreen.backingScaleFactor ?: 2;
    l.frame = frame;
    return l;
}

- (void)setText:(NSString*)text {
    [self setText: text animated: YES];
}

- (void)setText:(NSString*)text animated:(BOOL)animated {
    text = text ?: @"";
    NSString* old = _text;
    _text = [text copy];
    [self invalidateIntrinsicContentSize];

    // different length (e.g. "Finishing"): rebuild without rolling
    BOOL sameShape = old.length == text.length && _slots.count == text.length;
    if (!sameShape) animated = NO;

    // lay the characters out centred in the view
    CGFloat total = self.intrinsicContentSize.width;
    CGFloat x = floor((self.bounds.size.width - total) / 2);
    CGFloat h = self.lineHeight;
    CGFloat y = floor((self.bounds.size.height - h) / 2);

    if (!sameShape) {
        for (CALayer* l in _slots) [l removeFromSuperlayer];
        [_slots removeAllObjects];
    }

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    for (NSUInteger i = 0; i < text.length; i++) {
        NSString* c = [text substringWithRange: NSMakeRange(i, 1)];
        CGFloat w = [self widthOfCharacter: c];
        CGRect frame = CGRectMake(x, y, w, h);
        x += w;

        if (!sameShape) {
            CATextLayer* l = [self layerForCharacter: c frame: frame];
            [self.layer addSublayer: l];
            [_slots addObject: l];
            continue;
        }

        CATextLayer* current = _slots[i];
        [CATransaction begin];
        [CATransaction setDisableActions: YES];
        current.frame = frame;
        [CATransaction commit];
        if ([current.string isEqual: c]) continue;

        if (!animated) {
            [CATransaction begin];
            [CATransaction setDisableActions: YES];
            current.string = c;
            [CATransaction commit];
            continue;
        }

        // the new digit comes in from above while the old one slides down and fades
        CATextLayer* incoming = [self layerForCharacter: c frame: frame];
        [self.layer addSublayer: incoming];
        _slots[i] = incoming;

        CAMediaTimingFunction* ease = [CAMediaTimingFunction functionWithControlPoints: 0.3 : 0.9 : 0.3 : 1];
        if (reduceMotion) {
            CABasicAnimation* fadeIn = [CABasicAnimation animationWithKeyPath: @"opacity"];
            fadeIn.fromValue = @0; fadeIn.toValue = @1; fadeIn.duration = kRollDuration;
            [incoming addAnimation: fadeIn forKey: @"in"];
        } else {
            CABasicAnimation* rollIn = [CABasicAnimation animationWithKeyPath: @"position.y"];
            rollIn.fromValue = @(incoming.position.y - h);
            rollIn.toValue = @(incoming.position.y);
            rollIn.duration = kRollDuration;
            rollIn.timingFunction = ease;
            [incoming addAnimation: rollIn forKey: @"in"];
        }

        CALayer* outgoing = current;
        [CATransaction begin];
        [CATransaction setCompletionBlock: ^{ [outgoing removeFromSuperlayer]; }];
        CABasicAnimation* fadeOut = [CABasicAnimation animationWithKeyPath: @"opacity"];
        fadeOut.fromValue = @1; fadeOut.toValue = @0;
        CAAnimationGroup* out = [CAAnimationGroup animation];
        if (reduceMotion) {
            out.animations = @[fadeOut];
        } else {
            CABasicAnimation* rollOut = [CABasicAnimation animationWithKeyPath: @"position.y"];
            rollOut.fromValue = @(outgoing.position.y);
            rollOut.toValue = @(outgoing.position.y + h);
            out.animations = @[rollOut, fadeOut];
        }
        out.duration = kRollDuration;
        out.timingFunction = ease;
        out.fillMode = kCAFillModeForwards;
        out.removedOnCompletion = NO;
        [outgoing addAnimation: out forKey: @"out"];
        [CATransaction commit];
    }
}

- (void)layout {
    [super layout];
    // re-centre for the new size
    [self setText: self.text animated: NO];
}

@end
