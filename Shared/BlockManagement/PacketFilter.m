//
//  PacketFilter.m
//  SelfControl
//
//  Created by Charles Stigler on 6/29/14.
//
//

#import "PacketFilter.h"

NSString* const kPfctlExecutablePath = @"/sbin/pfctl";
NSString* const kPFConfPath = @"/etc/pf.conf";
NSString* const kPFAnchorCommand = @"anchor \"" SC_BUNDLE_PREFIX_STR "\"";
// The anchor name and path as they appear in pf.conf, *with* the closing quote, so these
// never match other anchors whose names start with the same prefix (e.g. the DNS filter's
// "<prefix>.dns" anchor).
static NSString* const kQuotedAnchorName = @"\"" SC_BUNDLE_PREFIX_STR "\"";
static NSString* const kQuotedAnchorPath = @"\"/etc/pf.anchors/" SC_BUNDLE_PREFIX_STR "\"";

@implementation PacketFilter

NSFileHandle* appendFileHandle;

+ (BOOL)blockFoundInPF {
    // last try if we can't find a block anywhere: check the host file, and see if a block is in there
    NSString* pfConfContents = [NSString stringWithContentsOfFile: kPFConfPath encoding: NSUTF8StringEncoding error: NULL];
    if(pfConfContents != nil && [pfConfContents rangeOfString: kPFAnchorCommand].location != NSNotFound) {
        return YES;
    }

    return NO;
}

- (PacketFilter*)initAsAllowlist: (BOOL)allowlist {
	if (self = [super init]) {
		isAllowlist = allowlist;
		rules = [NSMutableString stringWithCapacity: 1000];
	}
	return self;
}

- (void)addBlockHeader:(NSMutableString*)configText {
	[configText appendString: @"# Options\n"
	 "set block-policy drop\n"
	 "set fingerprints \"/etc/pf.os\"\n"
	 "set ruleset-optimization basic\n"
	 "set skip on lo0\n"
	 "\n"
	 "#\n"
	 "# " SC_BUNDLE_PREFIX_STR " ruleset for SelfControl blocks\n"
	 "#\n"];

	if (isAllowlist) {
		[configText appendString: @"block return out proto tcp from any to any\n"
		 "block return out proto udp from any to any\n"
		 "\n"];
	}
}
- (void)addAllowlistFooter:(NSMutableString*)configText {
	[configText appendString: @"pass out proto tcp from any to any port 53\n"];
	[configText appendString: @"pass out proto udp from any to any port 53\n"];
	[configText appendString: @"pass out proto udp from any to any port 123\n"];
	[configText appendString: @"pass out proto udp from any to any port 67\n"];
	[configText appendString: @"pass out proto tcp from any to any port 67\n"];
	[configText appendString: @"pass out proto udp from any to any port 68\n"];
	[configText appendString: @"pass out proto tcp from any to any port 68\n"];
	[configText appendString: @"pass out proto udp from any to any port 5353\n"];
	[configText appendString: @"pass out proto tcp from any to any port 5353\n"];
}

- (NSArray<NSString*>*)ruleStringsForIP:(NSString*)ip port:(NSInteger)port maskLen:(NSInteger)maskLen {
    NSMutableString* rule = [NSMutableString stringWithString: @"from any to "];

    if (ip) {
        [rule appendString: ip];
    } else {
        [rule appendString: @"any"];
    }

    if (maskLen) {
        [rule appendString: [NSString stringWithFormat: @"/%ld", (long)maskLen]];
    }

    if (port) {
        [rule appendString: [NSString stringWithFormat: @" port %ld", (long)port]];
    }

    if (isAllowlist) {
        return @[
            [NSString stringWithFormat: @"pass out proto tcp %@\n", rule],
            [NSString stringWithFormat: @"pass out proto udp %@\n", rule]
        ];
    } else {
        return @[
            [NSString stringWithFormat: @"block return out proto tcp %@\n", rule],
            [NSString stringWithFormat: @"block return out proto udp %@\n", rule]
        ];
    }
}
- (void)addRuleWithIP:(NSString*)ip port:(NSInteger)port maskLen:(NSInteger)maskLen {
    @synchronized(self) {
        NSArray<NSString*>* ruleStrings = [self ruleStringsForIP: ip port: port maskLen: maskLen];
        for (NSString* ruleString in ruleStrings) {
            if (appendFileHandle) {
                [appendFileHandle writeData: [ruleString dataUsingEncoding:NSUTF8StringEncoding]];
            } else {
                [rules appendString: ruleString];
            }
        }
    }
}

- (void)writeConfiguration {
	NSMutableString* filterConfiguration = [NSMutableString stringWithCapacity: 1000];

	[self addBlockHeader: filterConfiguration];
	[filterConfiguration appendString: rules];

	if (isAllowlist) {
		[self addAllowlistFooter: filterConfiguration];
	}

	[filterConfiguration writeToFile: SC_PF_ANCHOR_PATH atomically: true encoding: NSUTF8StringEncoding error: nil];
}

- (void)enterAppendMode {
    if (isAllowlist) {
        NSLog(@"WARNING: Can't append rules to allowlist blocks - ignoring");
        return;
    }

    // open the file and prepare to write to the very bottom (no footer since it's not an allowlist)
    appendFileHandle = [NSFileHandle fileHandleForWritingAtPath: SC_PF_ANCHOR_PATH];
    if (!appendFileHandle) {
        NSLog(@"ERROR: Failed to get handle for pf.anchors file while attempting to append rules");
        return;
    }

    [appendFileHandle seekToEndOfFile];
}
- (void)finishAppending {
    [appendFileHandle closeFile];
    appendFileHandle = nil;
}

- (int)startBlock {
	[self addSelfControlConfig];
	[self writeConfiguration];

	NSArray* args = [@"-E -f /etc/pf.conf -F states" componentsSeparatedByString: @" "];

	NSTask* task = [[NSTask alloc] init];
	[task setLaunchPath: kPfctlExecutablePath];
	[task setArguments: args];

	NSPipe* inPipe = [[NSPipe alloc] init];
	NSFileHandle* readHandle = [inPipe fileHandleForReading];
	[task setStandardOutput: inPipe];
	[task setStandardError: inPipe];

	[task launch];
	NSString* pfctlOutput = [[NSString alloc] initWithData: [readHandle readDataToEndOfFile] encoding: NSUTF8StringEncoding];
	[readHandle closeFile];
	[task waitUntilExit];

	NSArray* lines = [pfctlOutput componentsSeparatedByString: @"\n"];
	for (NSString* line in lines) {
		if ([line hasPrefix: @"Token : "]) {
			[self writePFToken: [line substringFromIndex: [@"Token : " length]] error: nil];
			break;
		}
	}

	return [task terminationStatus];
}
- (int)refreshPFRules {
    NSArray* args = [@"-f /etc/pf.conf -F states" componentsSeparatedByString: @" "];

    NSTask* task = [[NSTask alloc] init];
    [task setLaunchPath: kPfctlExecutablePath];
    [task setArguments: args];
    [task launch];
    [task waitUntilExit];

    return [task terminationStatus];
}

- (void)writePFToken:(NSString*)token error:(NSError**)error {
	[token writeToFile: SC_PF_TOKEN_PATH atomically: YES encoding: NSUTF8StringEncoding error: error];
}
- (NSString*)readPFToken:(NSError**)error {
	return [NSString stringWithContentsOfFile: SC_PF_TOKEN_PATH encoding: NSUTF8StringEncoding error: error];
}

- (int)stopBlock:(BOOL)force {
	NSError* err;
	NSString* token = [self readPFToken: &err];

	[@"" writeToFile: SC_PF_ANCHOR_PATH atomically: true encoding: NSUTF8StringEncoding error: nil];
	NSString* mainConf = [NSString stringWithContentsOfFile: @"/etc/pf.conf" encoding: NSUTF8StringEncoding error: nil];
	NSArray* lines = [mainConf componentsSeparatedByString: @"\n"];
	NSMutableString* newConf = [NSMutableString stringWithCapacity: [mainConf length]];
	for (NSString* line in lines) {
		if ([line rangeOfString: kQuotedAnchorName].location == NSNotFound) {
			[newConf appendFormat: @"%@\n", line];
		}
	}
	newConf = [[newConf stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]] mutableCopy];
	[newConf appendString: @"\n"];
	[newConf writeToFile: @"/etc/pf.conf" atomically: true encoding: NSUTF8StringEncoding error: nil];

	NSString* commandString;
	if ([token length] && !force) {
		commandString = [NSString stringWithFormat: @"-X %@ -f /etc/pf.conf", token];
	} else {
		commandString = @"-d -f /etc/pf.conf";
	}
	NSArray* args = [commandString componentsSeparatedByString: @" "];

	NSTask* task = [NSTask launchedTaskWithLaunchPath: kPfctlExecutablePath arguments: args];
	[task waitUntilExit];

	// Reloading pf.conf drops the reference to our anchor, but the rules already loaded
	// into the anchor stay in the kernel. They're inert without the reference; flush them
	// anyway so no stale block rules are left behind.
	NSTask* flushTask = [NSTask launchedTaskWithLaunchPath: kPfctlExecutablePath arguments: @[@"-a", SC_PF_ANCHOR_NAME, @"-F", @"rules"]];
	[flushTask waitUntilExit];

	return [task terminationStatus];
}

- (void)addSelfControlConfig {
	NSMutableString* pfConf = [NSMutableString stringWithContentsOfFile: @"/etc/pf.conf" encoding: NSUTF8StringEncoding error: nil];

	if ([pfConf rangeOfString: kQuotedAnchorPath].location == NSNotFound) {
		[pfConf appendString: @"\n"
		 "anchor \"" SC_BUNDLE_PREFIX_STR "\"\n"
		 "load anchor \"" SC_BUNDLE_PREFIX_STR "\" from \"/etc/pf.anchors/" SC_BUNDLE_PREFIX_STR "\"\n"];
	}

	[pfConf writeToFile: @"/etc/pf.conf" atomically: true encoding: NSUTF8StringEncoding error: nil];
}

+ (BOOL)isEnabled {
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath: kPfctlExecutablePath];
	task.arguments = @[@"-s", @"info"];
	NSPipe* pipe = [NSPipe pipe];
	task.standardOutput = pipe;
	task.standardError = [NSFileHandle fileHandleWithNullDevice];
	if (![task launchAndReturnError: nil]) return NO;
	NSData* out = [pipe.fileHandleForReading readDataToEndOfFile];
	[task waitUntilExit];
	NSString* info = [[NSString alloc] initWithData: out encoding: NSUTF8StringEncoding];
	return [info rangeOfString: @"Status: Enabled"].location != NSNotFound;
}

- (BOOL)containsSelfControlBlock {
	NSString* mainConf = [NSString stringWithContentsOfFile: @"/etc/pf.conf" encoding: NSUTF8StringEncoding error: nil];
	if (mainConf == nil || [mainConf rangeOfString: kQuotedAnchorName].location == NSNotFound) return NO;
	// After a reboot macOS loads pf.conf but leaves pf disabled, so the rules are there but
	// not enforced. Report that as "missing" so the integrity check re-enables pf.
	return [PacketFilter isEnabled];
}

@end
