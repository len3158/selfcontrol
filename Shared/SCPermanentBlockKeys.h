//
//  SCPermanentBlockKeys.h
//  SelfControl
//
//  Keys of the change dictionary sent to the daemon's updatePermanentBlock: XPC method
//  (applied by SCPermanentBlock in the daemon). Shared by the app, the CLI and the daemon.
//

#define SC_PERMANENT_CHANGE_ENABLE            @"enable"           // @YES: turn the permanent block on
#define SC_PERMANENT_CHANGE_ADD_SOURCES       @"addSources"       // NSArray<NSString*> of https:// URLs or file:// paths
#define SC_PERMANENT_CHANGE_REMOVE_SOURCES    @"removeSources"    // NSArray<NSString*>
#define SC_PERMANENT_CHANGE_ADD_DOMAINS       @"addDomains"       // NSArray<NSString*>
#define SC_PERMANENT_CHANGE_REMOVE_DOMAINS    @"removeDomains"    // NSArray<NSString*>
#define SC_PERMANENT_CHANGE_ADD_PROTECTED     @"addProtected"     // NSArray<NSString*>
#define SC_PERMANENT_CHANGE_REMOVE_PROTECTED  @"removeProtected"  // NSArray<NSString*>
#define SC_PERMANENT_CHANGE_UPDATE_NOW        @"updateNow"        // @YES: fetch every list now
// @YES / @NO: make iCloud Private Relay unavailable while a block is active (its relay
// names stop resolving, so Safari falls back to normal DNS). Off by default.
#define SC_PERMANENT_CHANGE_BLOCK_PRIVATE_RELAY @"blockPrivateRelay"

// Trial (PermanentBlockDesign.md section 7): for 24 hours after it's added, a list or a
// domain added by hand can be removed without the challenge (a bad list, a typo). The
// daemon refuses these once the trial is over. "Commit" ends the trial early.
#define SC_PERMANENT_TRIAL_SECONDS            (24 * 60 * 60)
#define SC_PERMANENT_CHANGE_TRIAL_REMOVE_SOURCES @"trialRemoveSources"   // NSArray<NSString*> URLs
#define SC_PERMANENT_CHANGE_TRIAL_REMOVE_DOMAINS @"trialRemoveDomains"   // NSArray<NSString*>
#define SC_PERMANENT_CHANGE_COMMIT_SOURCES       @"commitSources"        // NSArray<NSString*> URLs
#define SC_PERMANENT_CHANGE_COMMIT_DOMAINS       @"commitDomains"        // NSArray<NSString*>
