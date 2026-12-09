//
//  SCPermanentBlockWindowController.m
//  SelfControl
//

#import "SCPermanentBlockWindowController.h"
#import "SCPermanentClient.h"
#import "SCChallengeSheet.h"
#import "SCBlocklistParser.h"

static NSString* const kConfirmPhrase = @"I understand this block is permanent";

// What the user is told before turning the Private Relay option on (design doc §3).
static NSString* SCPrivateRelayExplanation(void) {
    return NSLocalizedString(@"iCloud Private Relay is an Apple privacy feature for Safari. It sends your browsing through Apple's servers, which can also let Safari slip past the block.\n\nWith this option on, Safari can't use Private Relay while a block is active.\n\u2022 What you give up: websites can see your internet address, and your internet provider can see which sites you visit, as on most networks.\n\u2022 What stays the same: the pages themselves are still encrypted.\n\nYou can turn it off later, after the usual waiting period.", nil);
}

@interface SCPermanentBlockWindowController () <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSDictionary* status;
@property (nonatomic, strong) NSTextField* statusLabel;
@property (nonatomic, strong) NSStackView* offStack;
@property (nonatomic, strong) NSStackView* onStack;
@property (nonatomic, strong) NSButton* includeCurrentCheckbox;
@property (nonatomic, strong) NSTextField* confirmField;
@property (nonatomic, strong) NSButton* turnOnButton;
@property (nonatomic, strong) NSTableView* listsTable;
@property (nonatomic, strong) NSTextField* listURLField;
@property (nonatomic, strong) NSTextField* domainField;
@property (nonatomic, strong) NSButton* privateRelayCheckbox;
@property (nonatomic, strong) NSProgressIndicator* spinner;
@property (nonatomic, strong) NSTextField* messageLabel;
@property (nonatomic, strong) NSTextField* myDomainsLabel;
@property (nonatomic, strong) NSButton* showDomainsButton;
@property (nonatomic, strong) NSTextField* myDomainsList;
@end

@implementation SCPermanentBlockWindowController

+ (instancetype)sharedController {
    static SCPermanentBlockWindowController* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SCPermanentBlockWindowController new]; });
    return shared;
}

- (instancetype)init {
    NSWindow* window = [[NSWindow alloc] initWithContentRect: NSMakeRect(0, 0, 620, 520)
                                                   styleMask: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                                     backing: NSBackingStoreBuffered defer: YES];
    window.title = NSLocalizedString(@"Permanent Block", nil);
    window.minSize = NSMakeSize(560, 240);
    if (!(self = [super initWithWindow: window])) return nil;
    window.delegate = (id<NSWindowDelegate>)self;
    [self buildUI];
    return self;
}

#pragma mark - UI

static NSTextField* SCText(NSString* s, CGFloat size, BOOL bold) {
    NSTextField* l = [NSTextField wrappingLabelWithString: s];
    l.font = bold ? [NSFont boldSystemFontOfSize: size] : [NSFont systemFontOfSize: size];
    return l;
}

static NSTextField* SCField(NSString* placeholder) {
    NSTextField* f = [NSTextField textFieldWithString: @""];
    f.placeholderString = placeholder;
    return f;
}

static NSStackView* SCRow(NSArray<NSView*>* views) {
    NSStackView* row = [NSStackView stackViewWithViews: views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.spacing = 8;
    return row;
}

- (void)buildUI {
    NSView* content = self.window.contentView;

    self.statusLabel = SCText(@"", 15, YES);

    // --- turning it on
    NSTextField* explain = SCText(NSLocalizedString(@"A permanent block has no end date and no stop button. It blocks the domains you choose and the blocklists you subscribe to, including every subdomain, and it stays on through restarts. You can add to it at any time. Anything that weakens it (removing a domain or a list) is possible but deliberately slow, and Heimdall Killer remains the emergency exit.", nil), 13, NO);
    self.includeCurrentCheckbox = [NSButton checkboxWithTitle: NSLocalizedString(@"Include the sites in my current blocklist", nil) target: nil action: nil];
    self.includeCurrentCheckbox.state = NSControlStateValueOn;
    NSTextField* prompt = SCText([NSString stringWithFormat: NSLocalizedString(@"To turn it on, type: %@", nil), kConfirmPhrase], 13, NO);
    self.confirmField = SCField(NSLocalizedString(@"Type the sentence above", nil));
    self.turnOnButton = [NSButton buttonWithTitle: NSLocalizedString(@"Turn On Permanent Block", nil) target: self action: @selector(turnOn:)];
    self.offStack = [NSStackView stackViewWithViews: @[explain, self.includeCurrentCheckbox, prompt, self.confirmField, self.turnOnButton]];

    // --- while it's on
    NSTextField* listsTitle = SCText(NSLocalizedString(@"Subscribed blocklists (updated daily)", nil), 13, YES);
    self.listsTable = [NSTableView new];
    for (NSArray* col in @[@[@"url", NSLocalizedString(@"List", nil), @280], @[@"count", NSLocalizedString(@"Entries", nil), @70],
                           @[@"updated", NSLocalizedString(@"Updated", nil), @110], @[@"problem", NSLocalizedString(@"Last problem", nil), @140]]) {
        NSTableColumn* c = [[NSTableColumn alloc] initWithIdentifier: col[0]];
        c.title = col[1];
        c.width = [col[2] doubleValue];
        [self.listsTable addTableColumn: c];
    }
    self.listsTable.dataSource = self;
    self.listsTable.delegate = self;
    self.listsTable.usesAlternatingRowBackgroundColors = YES;
    NSScrollView* scroll = [NSScrollView new];
    scroll.documentView = self.listsTable;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant: 120].active = YES;

    self.listURLField = SCField(NSLocalizedString(@"https://… or file:///… (hosts, domain or AdBlock list)", nil));
    NSButton* subscribe = [NSButton buttonWithTitle: NSLocalizedString(@"Subscribe", nil) target: self action: @selector(subscribe:)];
    NSButton* updateNow = [NSButton buttonWithTitle: NSLocalizedString(@"Update Now", nil) target: self action: @selector(updateNow:)];

    NSTextField* domainTitle = SCText(NSLocalizedString(@"Block a domain (and all its subdomains)", nil), 13, YES);
    self.domainField = SCField(NSLocalizedString(@"domain.example", nil));
    NSButton* block = [NSButton buttonWithTitle: NSLocalizedString(@"Block", nil) target: self action: @selector(blockDomain:)];

    // the domains you added yourself: hidden until you ask (screenshots, screen sharing)
    self.myDomainsLabel = SCText(@"", 13, NO);
    self.showDomainsButton = [NSButton buttonWithTitle: NSLocalizedString(@"Show", nil) target: self action: @selector(toggleMyDomains:)];
    self.myDomainsList = SCText(@"", 13, NO);
    self.myDomainsList.selectable = YES;
    self.myDomainsList.hidden = YES;

    self.privateRelayCheckbox = [NSButton checkboxWithTitle: NSLocalizedString(@"Also prevent iCloud Private Relay from bypassing the block", nil) target: self action: @selector(togglePrivateRelay:)];
    NSTextField* relayHint = SCText(NSLocalizedString(@"Off by default. Turning it on asks you to confirm what it changes.", nil), 11, NO);
    relayHint.textColor = NSColor.secondaryLabelColor;

    self.onStack = [NSStackView stackViewWithViews: @[listsTitle, scroll, SCRow(@[self.listURLField, subscribe, updateNow]),
                                                      domainTitle, SCRow(@[self.domainField, block]),
                                                      SCRow(@[self.myDomainsLabel, self.showDomainsButton]), self.myDomainsList,
                                                      self.privateRelayCheckbox, relayHint]];

    self.spinner = [NSProgressIndicator new];
    self.spinner.style = NSProgressIndicatorStyleSpinning;
    self.spinner.controlSize = NSControlSizeSmall;
    self.spinner.displayedWhenStopped = NO;
    self.messageLabel = SCText(@"", 12, NO);
    self.messageLabel.textColor = NSColor.secondaryLabelColor;

    NSStackView* root = [NSStackView stackViewWithViews: @[self.statusLabel, self.offStack, self.onStack, SCRow(@[self.spinner, self.messageLabel])]];
    for (NSStackView* s in @[root, self.offStack, self.onStack]) {
        s.orientation = NSUserInterfaceLayoutOrientationVertical;
        s.alignment = NSLayoutAttributeLeading;
        s.spacing = 10;
    }
    root.spacing = 16;
    root.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview: root];
    [NSLayoutConstraint activateConstraints: @[
        [root.topAnchor constraintEqualToAnchor: content.topAnchor constant: 20],
        [root.leadingAnchor constraintEqualToAnchor: content.leadingAnchor constant: 20],
        [root.trailingAnchor constraintEqualToAnchor: content.trailingAnchor constant: -20],
        [root.bottomAnchor constraintLessThanOrEqualToAnchor: content.bottomAnchor constant: -20],
        [self.offStack.widthAnchor constraintEqualToAnchor: root.widthAnchor],
        [self.onStack.widthAnchor constraintEqualToAnchor: root.widthAnchor],
        [scroll.widthAnchor constraintEqualToAnchor: self.onStack.widthAnchor],
        [self.confirmField.widthAnchor constraintEqualToConstant: 320],
    ]];
    [self.listURLField.widthAnchor constraintGreaterThanOrEqualToConstant: 340].active = YES;
    [self.domainField.widthAnchor constraintGreaterThanOrEqualToConstant: 340].active = YES;
}

#pragma mark - State

- (void)showAndRefresh {
    [self.window center];
    [self showWindow: self];
    [self.window makeKeyAndOrderFront: self];
    [self refresh];
}

- (void)refresh {
    [[SCPermanentClient sharedClient] fetchStatus:^(NSDictionary* status) {
        self.status = status;
        [self updateUI];
    }];
}

- (void)updateUI {
    BOOL on = [self.status[@"enabled"] boolValue];
    self.offStack.hidden = on;
    self.onStack.hidden = !on;
    if (on) {
        NSDate* since = self.status[@"enabledAt"];
        NSString* sinceText = since ? [NSDateFormatter localizedStringFromDate: since dateStyle: NSDateFormatterMediumStyle timeStyle: NSDateFormatterNoStyle] : @"";
        // counts only, never domains
        NSUInteger entries = [self.status[@"blockedCount"] unsignedIntegerValue], lists = [self.status[@"sources"] count];
        self.statusLabel.stringValue = [NSString stringWithFormat: NSLocalizedString(@"Permanent block on since %@ \u2014 %lu %@ blocked, from %lu %@ and your own domains", nil),
                                        sinceText, (unsigned long)entries, entries == 1 ? NSLocalizedString(@"entry", nil) : NSLocalizedString(@"entries", nil),
                                        (unsigned long)lists, lists == 1 ? NSLocalizedString(@"list", nil) : NSLocalizedString(@"lists", nil)];
        NSUInteger mine = [self.status[@"manualCount"] unsignedIntegerValue];
        self.myDomainsLabel.stringValue = [NSString stringWithFormat: NSLocalizedString(@"Your own domains: %lu", nil), (unsigned long)mine];
        self.showDomainsButton.enabled = mine > 0;
        if (!self.myDomainsList.hidden) [self loadMyDomains];
    } else {
        self.statusLabel.stringValue = NSLocalizedString(@"Permanent block: off", nil);
    }
    self.privateRelayCheckbox.state = [self.status[@"blockPrivateRelay"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    [self.listsTable reloadData];

    // fit the window to what's shown (the "off" view is much shorter than the "on" view)
    [self.window.contentView layoutSubtreeIfNeeded];
    NSView* root = self.window.contentView.subviews.firstObject;
    CGFloat height = root.fittingSize.height + 40;
    NSRect frame = self.window.frame;
    NSRect content = [self.window contentRectForFrameRect: frame];
    CGFloat delta = height - content.size.height;
    frame.size.height += delta;
    frame.origin.y -= delta;   // keep the title bar where it is
    [self.window setFrame: frame display: YES animate: self.window.isVisible];
}

- (void)run:(NSDictionary*)changes message:(NSString*)message done:(nullable void(^)(void))done {
    [self.spinner startAnimation: nil];
    self.messageLabel.stringValue = message;
    [[SCPermanentClient sharedClient] applyChanges: changes completion:^(NSError* error) {
        [self.spinner stopAnimation: nil];
        if (error != nil) {
            self.messageLabel.stringValue = @"";
            if (error.code != 1) [[NSAlert alertWithError: error] beginSheetModalForWindow: self.window completionHandler: nil];   // 1 = auth cancelled
        } else {
            self.messageLabel.stringValue = NSLocalizedString(@"Done.", nil);
            if (done) done();
        }
        [self refresh];
    }];
}

#pragma mark - Actions

- (void)toggleMyDomains:(id)sender {
    BOOL show = self.myDomainsList.hidden;
    self.myDomainsList.hidden = !show;
    self.showDomainsButton.title = show ? NSLocalizedString(@"Hide", nil) : NSLocalizedString(@"Show", nil);
    if (show) [self loadMyDomains];
    [self updateUI];
}

- (void)loadMyDomains {
    [[SCPermanentClient sharedClient] fetchManualDomains:^(NSArray<NSString*>* domains) {
        self.myDomainsList.stringValue = domains.count ? [domains componentsJoinedByString: @"\n"] : NSLocalizedString(@"(none)", nil);
    }];
}

// hide the list again whenever the window closes
- (void)windowWillClose:(NSNotification*)note {
    self.myDomainsList.hidden = YES;
    self.myDomainsList.stringValue = @"";
    self.showDomainsButton.title = NSLocalizedString(@"Show", nil);
}

// The user's current blocklist, reduced to plain domains (IP addresses and ports are
// handled by timed blocks only).
- (NSArray<NSString*>*)currentBlocklistDomains {
    NSMutableArray* domains = [NSMutableArray array];
    for (NSString* entry in [[NSUserDefaults standardUserDefaults] arrayForKey: @"Blocklist"]) {
        if (![entry isKindOfClass: NSString.class]) continue;
        NSString* host = entry;
        NSRange r = [host rangeOfString: @"://"];
        if (r.location != NSNotFound) host = [host substringFromIndex: NSMaxRange(r)];
        r = [host rangeOfString: @"/"];
        if (r.location != NSNotFound) host = [host substringToIndex: r.location];
        r = [host rangeOfString: @":"];
        if (r.location != NSNotFound) host = [host substringToIndex: r.location];
        NSString* d = [SCBlocklistParser normalizedDomain: host];
        if (d && ![domains containsObject: d]) [domains addObject: d];
    }
    return domains;
}

- (void)turnOn:(id)sender {
    if (![[self.confirmField.stringValue stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceCharacterSet] isEqualToString: kConfirmPhrase]) {
        NSBeep();
        self.messageLabel.stringValue = [NSString stringWithFormat: NSLocalizedString(@"Type “%@” exactly to turn it on.", nil), kConfirmPhrase];
        return;
    }
    NSMutableDictionary* changes = [@{SC_PERMANENT_CHANGE_ENABLE: @YES} mutableCopy];
    if (self.includeCurrentCheckbox.state == NSControlStateValueOn) {
        NSArray* domains = [self currentBlocklistDomains];
        if (domains.count) changes[SC_PERMANENT_CHANGE_ADD_DOMAINS] = domains;
    }
    [self run: changes message: NSLocalizedString(@"Turning on the permanent block…", nil) done:^{ self.confirmField.stringValue = @""; }];
}

- (void)subscribe:(id)sender {
    NSString* url = [self.listURLField.stringValue stringByTrimmingCharactersInSet: NSCharacterSet.whitespaceCharacterSet];
    if (url.length == 0) return;
    [self run: @{SC_PERMANENT_CHANGE_ADD_SOURCES: @[url]} message: NSLocalizedString(@"Downloading the list…", nil)
         done:^{ self.listURLField.stringValue = @""; }];
}

- (void)updateNow:(id)sender {
    [self run: @{SC_PERMANENT_CHANGE_UPDATE_NOW: @YES} message: NSLocalizedString(@"Updating all lists…", nil) done: nil];
}

- (void)blockDomain:(id)sender {
    NSString* d = [SCBlocklistParser normalizedDomain: self.domainField.stringValue];
    if (d == nil) { NSBeep(); self.messageLabel.stringValue = NSLocalizedString(@"That isn't a valid domain name.", nil); return; }
    [self run: @{SC_PERMANENT_CHANGE_ADD_DOMAINS: @[d]} message: NSLocalizedString(@"Blocking…", nil) done:^{ self.domainField.stringValue = @""; }];
}

- (void)togglePrivateRelay:(NSButton*)sender {
    BOOL wantOn = sender.state == NSControlStateValueOn;
    sender.state = wantOn ? NSControlStateValueOff : NSControlStateValueOn;   // until confirmed
    if (wantOn) {
        NSAlert* alert = [NSAlert new];
        alert.messageText = NSLocalizedString(@"Prevent iCloud Private Relay from bypassing the block?", nil);
        alert.informativeText = SCPrivateRelayExplanation();
        [alert addButtonWithTitle: NSLocalizedString(@"Turn On", nil)];
        [alert addButtonWithTitle: NSLocalizedString(@"Cancel", nil)];
        [alert beginSheetModalForWindow: self.window completionHandler:^(NSModalResponse r) {
            if (r == NSAlertFirstButtonReturn) {
                [self run: @{SC_PERMANENT_CHANGE_BLOCK_PRIVATE_RELAY: @YES} message: NSLocalizedString(@"Saving…", nil) done: nil];
            }
        }];
    } else {
        // turning it off weakens the block
        [SCChallengeSheet runOnWindow: self.window action: NSLocalizedString(@"let iCloud Private Relay bypass the block again", nil) completion:^(BOOL passed) {
            if (passed) [self run: @{SC_PERMANENT_CHANGE_BLOCK_PRIVATE_RELAY: @NO} message: NSLocalizedString(@"Saving…", nil) done: nil];
        }];
    }
}

#pragma mark - Lists table

- (NSArray*)sources {
    return self.status[@"sources"] ?: @[];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
    return (NSInteger)self.sources.count;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    NSDictionary* s = self.sources[(NSUInteger)row];
    NSString* text = @"";
    if ([column.identifier isEqualToString: @"url"]) text = s[@"url"];
    else if ([column.identifier isEqualToString: @"count"]) text = s[@"count"] ? [s[@"count"] stringValue] : @"–";
    else if ([column.identifier isEqualToString: @"updated"]) text = s[@"lastSuccess"] ? [NSDateFormatter localizedStringFromDate: s[@"lastSuccess"] dateStyle: NSDateFormatterShortStyle timeStyle: NSDateFormatterShortStyle] : @"never";
    else if ([column.identifier isEqualToString: @"problem"]) text = s[@"lastError"] ?: @"";
    NSTextField* cell = [NSTextField labelWithString: text];
    cell.lineBreakMode = NSLineBreakByTruncatingMiddle;
    cell.toolTip = text;
    return cell;
}

@end
