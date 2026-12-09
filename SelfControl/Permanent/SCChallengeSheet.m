//
//  SCChallengeSheet.m
//  SelfControl
//

#import "SCChallengeSheet.h"

static NSTimeInterval sWaitSeconds = 30;
static const NSUInteger kCodeLength = 40;

// A text field that refuses paste (and drag-and-drop of text).
@interface SCNoPasteTextField : NSTextField
@end

@interface SCNoPasteTextView : NSTextView
@end

@implementation SCNoPasteTextView
- (void)paste:(id)sender { NSBeep(); }
- (void)pasteAsPlainText:(id)sender { NSBeep(); }
- (void)pasteAsRichText:(id)sender { NSBeep(); }
- (NSArray<NSPasteboardType>*)readablePasteboardTypes { return @[]; }
- (NSArray<NSPasteboardType>*)acceptableDragTypes { return @[]; }
@end

@implementation SCNoPasteTextField
@end

@interface SCNoPasteFieldCell : NSTextFieldCell
@end

@implementation SCNoPasteFieldCell
- (NSTextView*)fieldEditorForView:(NSView*)controlView {
    static SCNoPasteTextView* editor;
    if (editor == nil) {
        editor = [[SCNoPasteTextView alloc] initWithFrame: NSZeroRect];
        editor.fieldEditor = YES;
        editor.automaticTextReplacementEnabled = NO;
        editor.automaticSpellingCorrectionEnabled = NO;
        editor.automaticQuoteSubstitutionEnabled = NO;
        editor.automaticDashSubstitutionEnabled = NO;
    }
    return editor;
}
@end

@interface SCChallengeSheet () <NSTextFieldDelegate>
@property (nonatomic, strong) NSWindow* sheet;
@property (nonatomic, strong) NSWindow* parent;
@property (nonatomic, copy) NSString* code;
@property (nonatomic, strong) NSTextField* codeLabel;
@property (nonatomic, strong) NSTextField* countdownLabel;
@property (nonatomic, strong) SCNoPasteTextField* input;
@property (nonatomic, strong) NSButton* confirmButton;
@property (nonatomic, strong) NSTimer* timer;
@property (nonatomic, strong) NSDate* unlockDate;
@property (nonatomic, copy) void (^completion)(BOOL);
@end

@implementation SCChallengeSheet

static SCChallengeSheet* sActive;   // keeps the running challenge alive

+ (NSTimeInterval)waitSeconds { return sWaitSeconds; }
+ (void)setWaitSeconds:(NSTimeInterval)s { sWaitSeconds = s; }

+ (NSString*)randomCodeOfLength:(NSUInteger)length {
    // no look-alike characters (0/O, 1/l/I) so it's about patience, not eyesight
    static NSString* alphabet = @"abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789";
    NSMutableString* code = [NSMutableString stringWithCapacity: length];
    for (NSUInteger i = 0; i < length; i++) {
        if (i > 0 && i % 5 == 0) [code appendString: @"-"];
        [code appendFormat: @"%C", [alphabet characterAtIndex: arc4random_uniform((uint32_t)alphabet.length)]];
    }
    return code;
}

+ (void)runOnWindow:(NSWindow*)window action:(NSString*)actionDescription completion:(void(^)(BOOL passed))completion {
    SCChallengeSheet* c = [SCChallengeSheet new];
    c.parent = window;
    c.completion = completion;
    c.code = [self randomCodeOfLength: kCodeLength];
    sActive = c;
    [c buildWithAction: actionDescription];
    [window beginSheet: c.sheet completionHandler: nil];
    [c startCountdown];
}

static NSTextField* SCLabel(NSString* text, NSFont* font) {
    NSTextField* l = [NSTextField wrappingLabelWithString: text];
    l.font = font;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    return l;
}

- (void)buildWithAction:(NSString*)action {
    self.sheet = [[NSWindow alloc] initWithContentRect: NSMakeRect(0, 0, 520, 300)
                                             styleMask: NSWindowStyleMaskTitled
                                               backing: NSBackingStoreBuffered defer: NO];
    NSView* v = self.sheet.contentView;

    NSTextField* title = SCLabel(NSLocalizedString(@"This weakens your permanent block", nil), [NSFont boldSystemFontOfSize: 15]);
    NSTextField* body = SCLabel([NSString stringWithFormat: NSLocalizedString(@"You're about to %@. Take a moment: if this is an impulse, it will pass. When the wait is over, type the code below exactly to continue.", nil), action],
                                [NSFont systemFontOfSize: 13]);
    self.codeLabel = SCLabel(@"", [NSFont monospacedSystemFontOfSize: 15 weight: NSFontWeightMedium]);
    self.codeLabel.selectable = NO;
    self.codeLabel.stringValue = self.code;
    self.countdownLabel = SCLabel(@"", [NSFont systemFontOfSize: 12]);
    self.countdownLabel.textColor = NSColor.secondaryLabelColor;

    self.input = [SCNoPasteTextField new];
    self.input.cell = [SCNoPasteFieldCell new];
    self.input.editable = YES;
    self.input.bezeled = YES;
    self.input.bezelStyle = NSTextFieldRoundedBezel;
    self.input.font = [NSFont monospacedSystemFontOfSize: 14 weight: NSFontWeightRegular];
    self.input.placeholderString = NSLocalizedString(@"Type the code (paste is disabled)", nil);
    self.input.enabled = NO;
    self.input.delegate = self;
    self.input.translatesAutoresizingMaskIntoConstraints = NO;

    NSButton* cancel = [NSButton buttonWithTitle: NSLocalizedString(@"Cancel", nil) target: self action: @selector(cancel:)];
    cancel.keyEquivalent = @"\e";
    self.confirmButton = [NSButton buttonWithTitle: NSLocalizedString(@"Continue", nil) target: self action: @selector(confirm:)];
    self.confirmButton.enabled = NO;
    for (NSView* b in @[cancel, self.confirmButton]) b.translatesAutoresizingMaskIntoConstraints = NO;

    for (NSView* sub in @[title, body, self.codeLabel, self.countdownLabel, self.input, cancel, self.confirmButton]) [v addSubview: sub];
    NSDictionary* views = @{@"title": title, @"body": body, @"code": self.codeLabel, @"count": self.countdownLabel,
                            @"input": self.input, @"cancel": cancel, @"ok": self.confirmButton};
    for (NSString* name in @[@"title", @"body", @"code", @"count", @"input"]) {
        [v addConstraints: [NSLayoutConstraint constraintsWithVisualFormat: [NSString stringWithFormat: @"H:|-20-[%@]-20-|", name] options: 0 metrics: nil views: views]];
    }
    [v addConstraints: [NSLayoutConstraint constraintsWithVisualFormat: @"V:|-20-[title]-10-[body]-16-[code]-6-[count]-12-[input]-20-[ok]-20-|" options: 0 metrics: nil views: views]];
    [v addConstraints: [NSLayoutConstraint constraintsWithVisualFormat: @"H:[cancel]-10-[ok]-20-|" options: NSLayoutFormatAlignAllCenterY metrics: nil views: views]];
    [body.widthAnchor constraintEqualToConstant: 480].active = YES;
}

- (void)startCountdown {
    self.unlockDate = [NSDate dateWithTimeIntervalSinceNow: sWaitSeconds];
    [self tick];
    __weak typeof(self) weakSelf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval: 1 repeats: YES block:^(NSTimer* t) { [weakSelf tick]; }];
}

- (void)tick {
    NSInteger left = (NSInteger)ceil([self.unlockDate timeIntervalSinceNow]);
    if (left > 0) {
        self.countdownLabel.stringValue = [NSString stringWithFormat: NSLocalizedString(@"You can type the code in %ld seconds.", nil), (long)left];
        return;
    }
    [self.timer invalidate];
    self.timer = nil;
    self.countdownLabel.stringValue = NSLocalizedString(@"Type the code exactly, including the dashes.", nil);
    self.input.enabled = YES;
    [self.sheet makeFirstResponder: self.input];
}

- (void)controlTextDidChange:(NSNotification*)note {
    self.confirmButton.enabled = !self.timer && [self.input.stringValue isEqualToString: self.code];
}

- (void)finish:(BOOL)passed {
    [self.timer invalidate];
    [self.parent endSheet: self.sheet];
    void (^completion)(BOOL) = self.completion;
    sActive = nil;
    completion(passed);
}

- (void)cancel:(id)sender { [self finish: NO]; }

- (void)confirm:(id)sender {
    if (self.timer || ![self.input.stringValue isEqualToString: self.code]) { NSBeep(); return; }
    [self finish: YES];
}

@end
