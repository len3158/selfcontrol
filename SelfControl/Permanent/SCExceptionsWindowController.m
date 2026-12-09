//
//  SCExceptionsWindowController.m
//  SelfControl
//

#import "SCExceptionsWindowController.h"
#import "SCPermanentClient.h"
#import "SCChallengeSheet.h"
#import "SCBlocklistParser.h"

@interface SCExceptionsWindowController ()
@property (nonatomic, strong) NSDictionary* status;
@property (nonatomic, strong) NSTextField* unblockField;
@property (nonatomic, strong) NSPopUpButton* listPopup;
@property (nonatomic, strong) NSTextField* protectField;
@property (nonatomic, strong) NSTextField* summaryLabel;
@property (nonatomic, strong) NSTextField* messageLabel;
@end

@implementation SCExceptionsWindowController

+ (instancetype)sharedController {
    static SCExceptionsWindowController* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SCExceptionsWindowController new]; });
    return shared;
}

- (instancetype)init {
    NSWindow* window = [[NSWindow alloc] initWithContentRect: NSMakeRect(0, 0, 560, 400)
                                                   styleMask: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing: NSBackingStoreBuffered defer: YES];
    window.title = NSLocalizedString(@"Permanent Block Exceptions", nil);
    if (!(self = [super initWithWindow: window])) return nil;
    [self buildUI];
    return self;
}

static NSTextField* SCText(NSString* s, CGFloat size, BOOL bold) {
    NSTextField* l = [NSTextField wrappingLabelWithString: s];
    l.font = bold ? [NSFont boldSystemFontOfSize: size] : [NSFont systemFontOfSize: size];
    return l;
}

- (void)buildUI {
    NSTextField* intro = SCText(NSLocalizedString(@"Each change here weakens your permanent block, so each one asks you to wait and then type a code. If you're here on an impulse, close this window: the feeling will pass.", nil), 13, NO);
    self.summaryLabel = SCText(@"", 12, NO);
    self.summaryLabel.textColor = NSColor.secondaryLabelColor;

    self.unblockField = [NSTextField textFieldWithString: @""];
    self.unblockField.placeholderString = NSLocalizedString(@"domain.example", nil);
    NSButton* unblock = [NSButton buttonWithTitle: NSLocalizedString(@"Unblock…", nil) target: self action: @selector(unblock:)];

    self.listPopup = [NSPopUpButton new];
    NSButton* unsubscribe = [NSButton buttonWithTitle: NSLocalizedString(@"Unsubscribe…", nil) target: self action: @selector(unsubscribe:)];

    self.protectField = [NSTextField textFieldWithString: @""];
    self.protectField.placeholderString = NSLocalizedString(@"domain.example (e.g. your bank or work tools)", nil);
    NSButton* protect = [NSButton buttonWithTitle: NSLocalizedString(@"Protect…", nil) target: self action: @selector(protect:)];

    self.messageLabel = SCText(@"", 12, NO);
    self.messageLabel.textColor = NSColor.secondaryLabelColor;

    NSArray* rows = @[intro, self.summaryLabel,
                      SCText(NSLocalizedString(@"Unblock a domain (type it; it stays unblocked even if a list contains it)", nil), 13, YES),
                      [NSStackView stackViewWithViews: @[self.unblockField, unblock]],
                      SCText(NSLocalizedString(@"Unsubscribe from a list", nil), 13, YES),
                      [NSStackView stackViewWithViews: @[self.listPopup, unsubscribe]],
                      SCText(NSLocalizedString(@"Protect a domain from ever being blocked by a list", nil), 13, YES),
                      [NSStackView stackViewWithViews: @[self.protectField, protect]],
                      self.messageLabel];
    NSStackView* root = [NSStackView stackViewWithViews: rows];
    root.orientation = NSUserInterfaceLayoutOrientationVertical;
    root.alignment = NSLayoutAttributeLeading;
    root.spacing = 10;
    root.translatesAutoresizingMaskIntoConstraints = NO;
    NSView* content = self.window.contentView;
    [content addSubview: root];
    [NSLayoutConstraint activateConstraints: @[
        [root.topAnchor constraintEqualToAnchor: content.topAnchor constant: 20],
        [root.leadingAnchor constraintEqualToAnchor: content.leadingAnchor constant: 20],
        [root.trailingAnchor constraintEqualToAnchor: content.trailingAnchor constant: -20],
        [root.bottomAnchor constraintLessThanOrEqualToAnchor: content.bottomAnchor constant: -20],
        [intro.widthAnchor constraintEqualToAnchor: root.widthAnchor],
        [self.unblockField.widthAnchor constraintEqualToConstant: 340],
        [self.protectField.widthAnchor constraintEqualToConstant: 340],
        [self.listPopup.widthAnchor constraintEqualToConstant: 340],
    ]];
}

- (void)showAndRefresh {
    [self.window center];
    [self showWindow: self];
    [self refresh];
}

- (void)refresh {
    [[SCPermanentClient sharedClient] fetchStatus:^(NSDictionary* status) {
        self.status = status;
        [self.listPopup removeAllItems];
        for (NSDictionary* s in status[@"sources"] ?: @[]) [self.listPopup addItemWithTitle: s[@"url"]];
        self.listPopup.enabled = self.listPopup.numberOfItems > 0;
        // counts only
        self.summaryLabel.stringValue = [status[@"enabled"] boolValue]
            ? [NSString stringWithFormat: NSLocalizedString(@"Currently %lu unblocked exceptions and %lu protected domains.", nil),
               (unsigned long)[status[@"removedCount"] unsignedIntegerValue], (unsigned long)[status[@"protectedCount"] unsignedIntegerValue]]
            : NSLocalizedString(@"No permanent block is on.", nil);
    }];
}

- (void)challengeFor:(NSString*)action changes:(NSDictionary*)changes clear:(nullable NSTextField*)field {
    [SCChallengeSheet runOnWindow: self.window action: action completion:^(BOOL passed) {
        if (!passed) return;
        self.messageLabel.stringValue = NSLocalizedString(@"Saving…", nil);
        [[SCPermanentClient sharedClient] applyChanges: changes completion:^(NSError* error) {
            if (error != nil) {
                self.messageLabel.stringValue = @"";
                if (error.code != 1) [[NSAlert alertWithError: error] beginSheetModalForWindow: self.window completionHandler: nil];
            } else {
                self.messageLabel.stringValue = NSLocalizedString(@"Done.", nil);
                field.stringValue = @"";
            }
            [self refresh];
        }];
    }];
}

- (void)unblock:(id)sender {
    NSString* d = [SCBlocklistParser normalizedDomain: self.unblockField.stringValue];
    if (d == nil) { NSBeep(); return; }
    [self challengeFor: NSLocalizedString(@"unblock a domain", nil) changes: @{SC_PERMANENT_CHANGE_REMOVE_DOMAINS: @[d]} clear: self.unblockField];
}

- (void)unsubscribe:(id)sender {
    NSString* url = self.listPopup.titleOfSelectedItem;
    if (url.length == 0) { NSBeep(); return; }
    [self challengeFor: NSLocalizedString(@"unsubscribe from a blocklist", nil) changes: @{SC_PERMANENT_CHANGE_REMOVE_SOURCES: @[url]} clear: nil];
}

- (void)protect:(id)sender {
    NSString* d = [SCBlocklistParser normalizedDomain: self.protectField.stringValue];
    if (d == nil) { NSBeep(); return; }
    [self challengeFor: NSLocalizedString(@"protect a domain from being blocked", nil) changes: @{SC_PERMANENT_CHANGE_ADD_PROTECTED: @[d]} clear: self.protectField];
}

@end
