//
//  SCHeimdallIconView.m
//  Heimdall
//

#import "SCHeimdallIconView.h"
#import <QuartzCore/QuartzCore.h>

static CGColorRef SCColor(uint32_t rgb, CGFloat alpha) {
    return [NSColor colorWithSRGBRed: ((rgb >> 16) & 0xFF) / 255.0 green: ((rgb >> 8) & 0xFF) / 255.0 blue: (rgb & 0xFF) / 255.0 alpha: alpha].CGColor;
}

static CAShapeLayer* SCShape(CGPathRef path, uint32_t rgb) {
    CAShapeLayer* l = [CAShapeLayer layer];
    l.path = path;
    l.fillColor = SCColor(rgb, 1);
    return l;
}

static CGPathRef SCPolygon(const CGFloat* xy, int count) {
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p, NULL, xy[0], xy[1]);
    for (int i = 1; i < count; i++) CGPathAddLineToPoint(p, NULL, xy[2 * i], xy[2 * i + 1]);
    CGPathCloseSubpath(p);
    return (CGPathRef)CFAutorelease(p);
}

// a 120x120 container that rotates/scales about (cx, cy)
static CALayer* SCGroup(CGFloat cx, CGFloat cy) {
    CALayer* g = [CALayer layer];
    g.bounds = CGRectMake(0, 0, 120, 120);
    g.anchorPoint = CGPointMake(cx / 120.0, cy / 120.0);
    g.position = CGPointMake(cx, cy);
    return g;
}

@implementation SCHeimdallIconView {
    CALayer* _art;        // 120x120 artwork, scaled to the view
    CALayer* _night;      // darker tile while guarding
    CALayer* _spade;
    CALayer* _triangle;
    CALayer* _skull;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame: frame])) return nil;
    self.wantsLayer = YES;
    [self buildArtwork];
    [self applyGuarding: NO];
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)layout {
    [super layout];
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    [CATransaction begin];
    [CATransaction setDisableActions: YES];
    _art.bounds = CGRectMake(0, 0, 120, 120);
    _art.position = CGPointMake(NSMidX(self.bounds), NSMidY(self.bounds));
    _art.transform = CATransform3DMakeScale(side / 120.0, side / 120.0, 1);
    [CATransaction commit];
}

- (void)buildArtwork {
    _art = [CALayer layer];
    // the view is flipped, so AppKit gives its layer y-down geometry like the design
    [self.layer addSublayer: _art];

    // tile, its darker "night" variant, and a faint rim
    CAGradientLayer* tile = [CAGradientLayer layer];
    tile.frame = CGRectMake(4, 4, 112, 112);
    tile.cornerRadius = 26;
    tile.colors = @[(__bridge id)SCColor(0x3A5573, 1), (__bridge id)SCColor(0x1B2A3C, 1)];
    [_art addSublayer: tile];
    CAGradientLayer* night = [CAGradientLayer layer];
    night.frame = tile.frame;
    night.cornerRadius = 26;
    night.colors = @[(__bridge id)SCColor(0x2C4560, 1), (__bridge id)SCColor(0x121C27, 1)];
    _night = night;
    [_art addSublayer: night];
    CAShapeLayer* rim = [CAShapeLayer layer];
    rim.path = (CGPathRef)CFAutorelease(CGPathCreateWithRoundedRect(CGRectMake(4.5, 4.5, 111, 111), 25.5, 25.5, NULL));
    rim.fillColor = NULL;
    rim.strokeColor = SCColor(0xFFFFFF, 0.18);
    [_art addSublayer: rim];

    // spade (frosted glass: a light gradient masked by the spade shape)
    CGMutablePathRef spade = CGPathCreateMutable();
    CGAffineTransform t = CGAffineTransformMakeTranslation(10, 10);
    CGPathMoveToPoint(spade, &t, 50, 10);
    CGPathAddCurveToPoint(spade, &t, 34, 28, 14, 40, 14, 58);
    CGPathAddCurveToPoint(spade, &t, 14, 71, 25, 78, 36, 76);
    CGPathAddCurveToPoint(spade, &t, 41, 75, 45, 72, 47, 68);
    CGPathAddCurveToPoint(spade, &t, 46, 78, 42, 84, 35, 88);
    CGPathAddLineToPoint(spade, &t, 65, 88);
    CGPathAddCurveToPoint(spade, &t, 58, 84, 54, 78, 53, 68);
    CGPathAddCurveToPoint(spade, &t, 55, 72, 59, 75, 64, 76);
    CGPathAddCurveToPoint(spade, &t, 75, 78, 86, 71, 86, 58);
    CGPathAddCurveToPoint(spade, &t, 86, 40, 66, 28, 50, 10);
    CGPathCloseSubpath(spade);
    CAGradientLayer* glass = [CAGradientLayer layer];
    glass.frame = CGRectMake(0, 0, 120, 120);
    glass.colors = @[(__bridge id)SCColor(0xFFFFFF, 0.95), (__bridge id)SCColor(0xDCE6F1, 0.82)];
    CAShapeLayer* spadeMask = [CAShapeLayer layer];
    spadeMask.path = spade;
    glass.mask = spadeMask;
    CGPathRelease(spade);
    _spade = SCGroup(60, 66);
    [_spade addSublayer: glass];
    [_art addSublayer: _spade];

    // Penrose triangle: three solid tones (light outer, mid, dark inner faces)
    static const CGFloat faces[8][8] = {
        {91.7,71.1, 100.0,85.6, 16.7,85.6, 8.3,71.1},
        {91.7,100.0, 100.0,85.6, 16.7,85.6, 8.3,100.0},
        {33.3,27.8, 41.7,13.4, 83.3,85.6, 75.0,100.0},
        {58.3,13.4, 100.0,85.6, 83.3,85.6, 41.7,13.4},
        {91.7,100.0, 100.0,85.6, 83.3,85.6, 75.0,100.0},
        {0.0,85.6, 41.7,13.4, 50.0,27.8, 8.3,100.0},
        {58.3,13.4, 66.7,27.8, 50.0,27.8, 41.7,13.4},
        {25.0,100.0, 66.7,27.8, 50.0,27.8, 8.3,100.0},
    };
    static const uint32_t tones[8] = {0xAFC1D5, 0x56739A, 0xF3F6FA, 0xAFC1D5, 0x56739A, 0xF3F6FA, 0xAFC1D5, 0x56739A};
    CALayer* tri = [CALayer layer];
    tri.frame = CGRectMake(0, 0, 100, 100);
    for (int i = 0; i < 8; i++) [tri addSublayer: SCShape(SCPolygon(faces[i], 4), tones[i])];
    tri.anchorPoint = CGPointZero;
    tri.position = CGPointMake(19, 15);
    tri.transform = CATransform3DMakeScale(0.82, 0.82, 1);
    _triangle = SCGroup(60, 66);
    [_triangle addSublayer: tri];
    [_art addSublayer: _triangle];

    // skull: dark with a light outline so it reads on the spade, the triangle and the tile
    CALayer* skull = [CALayer layer];
    skull.bounds = CGRectMake(-20, -24, 40, 46);
    skull.position = CGPointZero;
    skull.anchorPoint = CGPointMake(0.5, 24.0 / 46.0);
    #define C(x, y, r) ((CGPathRef)CFAutorelease(CGPathCreateWithEllipseInRect(CGRectMake((x) - (r), (y) - (r), 2 * (r), 2 * (r)), NULL)))
    #define R(x, y, w, h, r) ((CGPathRef)CFAutorelease(CGPathCreateWithRoundedRect(CGRectMake(x, y, w, h), r, r, NULL)))
    [skull addSublayer: SCShape(C(0, -4, 19.5), 0xF3F6FA)];
    [skull addSublayer: SCShape(R(-11.5, 5, 23, 15.5, 6), 0xF3F6FA)];
    [skull addSublayer: SCShape(C(0, -4, 17), 0x142130)];
    [skull addSublayer: SCShape(R(-9, 6, 18, 12, 4), 0x142130)];
    [skull addSublayer: SCShape(C(-6.4, -4, 4.8), 0xF3F6FA)];
    [skull addSublayer: SCShape(C(6.4, -4, 4.8), 0xF3F6FA)];
    static const CGFloat nose[6] = {0, 2, -2.6, 6, 2.6, 6};
    [skull addSublayer: SCShape(SCPolygon(nose, 3), 0xF3F6FA)];
    #undef C
    #undef R
    // skull layers are drawn around (0,0); place that origin on the artwork
    for (CALayer* l in skull.sublayers) l.frame = skull.bounds, l.bounds = skull.bounds;
    _skull = [CALayer layer];
    _skull.bounds = CGRectMake(0, 0, 1, 1);
    [_skull addSublayer: skull];
    [_art addSublayer: _skull];
}

// end states (no animation logic here)
- (void)applyGuarding:(BOOL)guarding {
    _guarding = guarding;
    _night.opacity = guarding ? 1 : 0;
    _spade.opacity = guarding ? 0 : 1;
    _spade.transform = guarding ? CATransform3DConcat(CATransform3DMakeRotation(40 * M_PI / 180, 0, 0, 1), CATransform3DMakeScale(0.7, 0.7, 1)) : CATransform3DIdentity;
    _triangle.opacity = guarding ? 1 : 0;
    _triangle.transform = guarding ? CATransform3DIdentity : CATransform3DConcat(CATransform3DMakeRotation(-120 * M_PI / 180, 0, 0, 1), CATransform3DMakeScale(0.55, 0.55, 1));
    // the skull sits on the spade at rest, lower and a little smaller over the triangle
    _skull.position = guarding ? CGPointMake(60, 72) : CGPointMake(60, 60);
    _skull.transform = guarding ? CATransform3DMakeScale(0.86, 0.86, 1) : CATransform3DMakeScale(0.82, 0.82, 1);
}

- (void)setGuarding:(BOOL)guarding animated:(BOOL)animated {
    if (!animated) {
        [CATransaction begin];
        [CATransaction setDisableActions: YES];
        [self applyGuarding: guarding];
        [CATransaction commit];
        return;
    }
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    [CATransaction begin];
    [CATransaction setAnimationDuration: reduceMotion ? 0.3 : 1.1];
    [CATransaction setAnimationTimingFunction: reduceMotion ? [CAMediaTimingFunction functionWithName: kCAMediaTimingFunctionLinear]
                                                            : [CAMediaTimingFunction functionWithControlPoints: 0.22 : 0.8 : 0.2 : 1]];
    if (reduceMotion) {
        // crossfade only: jump the geometry, fade the opacity
        [CATransaction begin];
        [CATransaction setDisableActions: YES];
        BOOL from = self.guarding;
        [self applyGuarding: guarding];
        _night.opacity = from ? 1 : 0; _spade.opacity = from ? 0 : 1; _triangle.opacity = from ? 1 : 0;
        [CATransaction commit];
        _night.opacity = guarding ? 1 : 0; _spade.opacity = guarding ? 0 : 1; _triangle.opacity = guarding ? 1 : 0;
    } else {
        [self applyGuarding: guarding];
    }
    [CATransaction commit];
}

@end
