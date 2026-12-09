//
//  SCMiscUtilities.h
//  SelfControl
//
//  Created by Charles Stigler on 07/07/2018.
//

#import <Foundation/Foundation.h>
#import "SCMigrationUtilities.h"

// Holds utility methods for use throughout SelfControl


@interface SCMiscUtilities : NSObject

+ (dispatch_source_t)createDebounceDispatchTimer:(double) debounceTime queue:(dispatch_queue_t)queue block:(dispatch_block_t)block;

+ (NSString *)getSerialNumber;
+ (NSString *)sha1:(NSString*)stringToHash;

+ (BOOL)systemThirdPartyCrashReportingEnabled;

+ (NSArray<NSString*>*)cleanBlocklistEntry:(NSString*)rawEntry;

+ (NSArray<NSString*>*)cleanBlocklist:(NSArray<NSString*>*)blocklist;

+ (NSDictionary*) defaultsDictForUser:(uid_t)controllingUID;

+ (NSArray<NSURL*>*)allUserHomeDirectoryURLs:(NSError**)errPtr;

+ (BOOL)errorIsAuthCanceled:(NSError*)err;

+ (NSString*)killerKeyForDate:(NSDate*)date;

// Code-signing requirement that a peer must satisfy to talk to us over XPC.
// With a team ID (DEVELOPMENT_TEAM set): Apple-anchored, pinned to the team and identifiers.
// Without one (ad-hoc "Sign to Run Locally" dev builds): identifiers only, which is
// spoofable, so this logs a warning. Release builds must be signed with a team.
+ (NSString*)codeSigningRequirementForIdentifiers:(NSArray<NSString*>*)identifiers;

@end
