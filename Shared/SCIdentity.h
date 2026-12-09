//
//  SCIdentity.h
//  SelfControl
//
//  Single source of truth for this fork's identity.
//
//  Everything that identifies this build on a Mac — bundle IDs, the launchd
//  label / XPC Mach service of the helper daemon, authorization right names,
//  the pf anchor, the /etc/hosts markers, the secured settings file and the
//  distributed notification names — is derived from ONE build setting:
//
//      SC_BUNDLE_PREFIX   (Config/Base.xcconfig, override in Config/Local.xcconfig)
//
//  To rename the project (e.g. once there is an Apple Developer account), change
//  SC_BUNDLE_PREFIX only. Bundle identifiers in the targets and Info.plists are
//  built from the same setting, so they stay in sync automatically.
//
//  Why this matters: the official SelfControl (org.eyebeam.*) may be installed
//  on the same Mac. Sharing ANY of these resources would let one app read,
//  overwrite or clear the other's block. With a distinct prefix they are fully
//  isolated.
//

#ifndef SCIdentity_h
#define SCIdentity_h

#ifndef SC_BUNDLE_PREFIX_STR
#error "SC_BUNDLE_PREFIX_STR must be defined by the build settings (see Config/Base.xcconfig)"
#endif

// ---- Bundle identifiers (must match PRODUCT_BUNDLE_IDENTIFIER of each target) ----
// app:     $(SC_BUNDLE_PREFIX)
// CLI:     $(SC_BUNDLE_PREFIX).cli
// daemon:  $(SC_BUNDLE_PREFIX).daemon
#define SC_APP_BUNDLE_ID            @SC_BUNDLE_PREFIX_STR
#define SC_CLI_BUNDLE_ID            @SC_BUNDLE_PREFIX_STR ".cli"
#define SC_DAEMON_BUNDLE_ID         @SC_BUNDLE_PREFIX_STR ".daemon"

// ---- Helper daemon (SMAppService) ----
// launchd label == XPC Mach service name == daemon bundle id
#define SC_DAEMON_LABEL             SC_DAEMON_BUNDLE_ID
#define SC_DAEMON_MACH_SERVICE      SC_DAEMON_BUNDLE_ID
// launchd plist inside the app bundle: Contents/Library/LaunchDaemons/<name>
#define SC_DAEMON_PLIST_NAME        @SC_BUNDLE_PREFIX_STR ".daemon.plist"

// ---- Authorization Services rights (C strings) ----
#define SC_AUTH_RIGHT_START_BLOCK   SC_BUNDLE_PREFIX_STR ".startBlock"
#define SC_AUTH_RIGHT_MODIFY_BLOCK  SC_BUNDLE_PREFIX_STR ".modifyBlock"

// ---- Blocking resources on the system ----
#define SC_PF_ANCHOR_NAME           @SC_BUNDLE_PREFIX_STR
#define SC_PF_ANCHOR_PATH           @"/etc/pf.anchors/" SC_BUNDLE_PREFIX_STR
#define SC_HOSTS_BLOCK_HEADER       @"# BEGIN SELFCONTROL BLOCK [" SC_BUNDLE_PREFIX_STR "]"
#define SC_HOSTS_BLOCK_FOOTER       @"# END SELFCONTROL BLOCK [" SC_BUNDLE_PREFIX_STR "]"
// pfctl -E reference token; releasing someone else's token could disable pf for their block
#define SC_PF_TOKEN_PATH            @"/etc/" SC_BUNDLE_PREFIX_STR ".pftoken"

// ---- DNS filter (Documentation/PermanentBlockDesign.md, section 2) ----
// Its own pf anchor (rules that stop apps from bypassing the filter) and pfctl token,
// separate from the timed block's anchor so neither can remove the other.
#define SC_DNS_PF_ANCHOR_NAME       @SC_BUNDLE_PREFIX_STR ".dns"
#define SC_DNS_PF_ANCHOR_PATH       @"/etc/pf.anchors/" SC_BUNDLE_PREFIX_STR ".dns"
#define SC_DNS_PF_TOKEN_PATH        @"/etc/" SC_BUNDLE_PREFIX_STR ".dns.pftoken"
// The DNS servers each network service had before the filter took over, so they can be
// restored (also after a crash, at the next daemon start).
#define SC_DNS_BACKUP_PATH          @"/usr/local/etc/" SC_BUNDLE_PREFIX_STR ".dns-backup.plist"

// ---- Permanent block and list subscriptions (PermanentBlockDesign.md §4-7) ----
// Root-only state (sources, manual/removed/protected domains) and cached lists.
#define SC_PERMANENT_STATE_PATH     @"/usr/local/etc/" SC_BUNDLE_PREFIX_STR ".permanent.plist"
#define SC_PERMANENT_LISTS_DIR      @"/usr/local/etc/" SC_BUNDLE_PREFIX_STR ".lists"
// World-readable empty marker that only says "a permanent block is on" (no domains), so
// clients can check it without asking the daemon.
#define SC_PERMANENT_MARKER_PATH    @"/usr/local/etc/" SC_BUNDLE_PREFIX_STR ".permanent-enabled"

// SelfControl Killer's diagnostic log: root-owned, readable by admins (0640 root:admin),
// never synced or opened automatically, and never contains blocked domains.
#define SC_KILLER_LOG_PATH          @"/Library/Logs/" SC_BUNDLE_PREFIX_STR ".killer.log"

// ---- Secured settings (root-owned, written only by the daemon) ----
#define SC_SETTINGS_DIR             @"/usr/local/etc/"
// salt for the hashed settings file name (hash also includes the serial number)
#define SC_SETTINGS_NAME_SALT       @SC_BUNDLE_PREFIX_STR ".UserPreferences"

// ---- Distributed notifications ----
// posted only by the root daemon when it changes secured settings
#define SC_NOTIFICATION_SETTINGS_CHANGED       @SC_BUNDLE_PREFIX_STR ".SCSettingsValueChanged"
// posted by the root daemon to tell the app its configuration changed
#define SC_NOTIFICATION_CONFIGURATION_CHANGED  @SC_BUNDLE_PREFIX_STR ".SCConfigurationChanged"

// ---- Code signing ----
// Team ID from the DEVELOPMENT_TEAM build setting; empty for ad-hoc
// ("Sign to Run Locally") builds. See SCMiscUtilities +codeSigningRequirementForIdentifiers:.
#ifdef SC_TEAM_ID_STR
#define SC_TEAM_ID                  @SC_TEAM_ID_STR
#else
#define SC_TEAM_ID                  @""
#endif

#endif /* SCIdentity_h */
