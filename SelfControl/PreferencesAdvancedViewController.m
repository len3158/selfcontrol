//
//  PreferencesAdvancedViewController.m
//  SelfControl
//
//  Created by Charles Stigler on 9/27/14.
//
//

#import "PreferencesAdvancedViewController.h"
#import "SCSettings.h"
#import "SCExceptionsWindowController.h"

@interface PreferencesAdvancedViewController ()


@end

@implementation PreferencesAdvancedViewController

- (instancetype)init {
	return [super initWithNibName: @"PreferencesAdvancedViewController" bundle: nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // The deliberately out-of-the-way entry point to changes that weaken a permanent block
    // (PermanentBlockDesign.md section 7). Make room at the bottom of the pane for it.
    CGFloat extra = 44;
    for (NSView* sub in self.view.subviews) {
        NSRect f = sub.frame;
        f.origin.y += extra;
        sub.frame = f;
    }
    NSRect frame = self.view.frame;
    frame.size.height += extra;
    self.view.frame = frame;

    NSButton* exceptions = [NSButton buttonWithTitle: NSLocalizedString(@"Permanent block exceptions\u2026", nil)
                                              target: self action: @selector(openExceptions:)];
    exceptions.bezelStyle = NSBezelStyleInline;
    exceptions.controlSize = NSControlSizeSmall;
    exceptions.font = [NSFont systemFontOfSize: NSFont.smallSystemFontSize];
    [exceptions sizeToFit];
    exceptions.frame = NSMakeRect(20, 14, exceptions.frame.size.width, exceptions.frame.size.height);
    exceptions.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    [self.view addSubview: exceptions];
}

- (void)openExceptions:(id)sender {
    [[SCExceptionsWindowController sharedController] showAndRefresh];
}
    
#pragma mark MASPreferencesViewController

- (NSString*)identifier {
	return @"AdvancedPreferences";
}
- (NSImage *)toolbarItemImage {
	return [NSImage imageNamed: NSImageNameAdvanced];
}

- (NSString *)toolbarItemLabel {
	return NSLocalizedString(@"Advanced", @"Toolbar item name for the Advanced preference pane");
}

@end
