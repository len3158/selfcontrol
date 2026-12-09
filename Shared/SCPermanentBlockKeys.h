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
