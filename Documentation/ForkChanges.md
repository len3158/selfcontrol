# What this fork changes, and why

This document is for SelfControl's maintainers (current and past) and anyone comparing
this fork with upstream [SelfControlApp/selfcontrol](https://github.com/SelfControlApp/selfcontrol).
It summarizes every change since the fork point, upstream commit `34774c4`
("Add Touch ID support for authentication prompts (#918)"), so the code stays
understandable and maintainable on both sides.

Each section links the reasoning to the commit(s) that carry it; `git log 34774c4..`
has the full messages.

**At a glance**

| | Upstream (`34774c4`) | This fork |
|---|---|---|
| macOS | 10.10+ (deployment target 12 in practice) | **14 Sonoma or later** |
| Processors | Intel + Apple Silicon (universal) | **Apple Silicon**; a separate one-off Intel build for this release (section 9) |
| Builds with current Xcode | No (Sentry 7, TransformerKit, old deployment target) | Yes (Xcode 26/27) |
| Dependencies | CocoaPods | Swift Package Manager + vendored code |
| Helper install | `SMJobBless` on **every** block (deprecated) | `SMAppService`, registered once |
| Identity | `org.eyebeam.*` | Configurable prefix, currently `com.len3158.selfcontrol` |
| Project layout | Everything at the root | One folder per target (section 7) |
| Translations | ~85 `.strings` files in 14 `.lproj` folders | 8 String Catalogs (`.xcstrings`) |

Contents:

1. [Build system and dependencies](#1-build-system-and-dependencies)
2. [Fork identity and isolation from the official app](#2-fork-identity-and-isolation-from-the-official-app)
3. [Helper daemon: SMAppService instead of SMJobBless](#3-helper-daemon-smappservice-instead-of-smjobbless)
4. [Security fix: any process could end a block](#4-security-fix-any-process-could-end-a-block)
5. [Bug fixes](#5-bug-fixes)
6. [Code signing without a paid Apple Developer account](#6-code-signing-without-a-paid-apple-developer-account)
7. [Project layout (old path → new path)](#7-project-layout-old-path--new-path)
8. [Resources: asset catalogs and String Catalogs](#8-resources-asset-catalogs-and-string-catalogs)
9. [Intel build](#9-intel-build)
10. [Removed code and files](#10-removed-code-and-files)
11. [Testing in a VM](#11-testing-in-a-vm)
12. [Known limitations](#12-known-limitations)
13. [What was offered upstream](#13-what-was-offered-upstream)
14. [New: DNS filter, permanent block, blocklist subscriptions](#14-new-dns-filter-permanent-block-blocklist-subscriptions)
15. [Privacy: blocked domains never leave the user's control](#15-privacy-blocked-domains-never-leave-the-users-control)

---

## 1. Build system and dependencies

Commits: `347bcd3`, `f03c72c`

Upstream `master` no longer builds with a current Xcode. To fix that:

- **CocoaPods removed.** Sentry (8.x) and MASPreferences now come from Swift Package
  Manager. Xcode fetches them automatically.
- **TransformerKit and FormatterKit replaced** by a small `NSValueTransformer` subclass
  (`SCMinutesValueTransformer` in `SCDurationSlider.m`) and `NSDateComponentsFormatter`.
- **LetsMove** (public domain) is vendored in `Vendor/LetsMove` and compiled without ARC.
- **Deployment target macOS 14.0, `ARCHS = arm64`** (now set in `Config/Base.xcconfig`).
- **`version-header.h` is static.** The version comes from `MARKETING_VERSION` through a
  preprocessor definition. The old generated header raced the SCKillerHelper build.
- **Configuration lives in `Config/Base.xcconfig`**, with machine-specific overrides in a
  gitignored `Config/Local.xcconfig` (see `Local.xcconfig.example`): Sentry DSN, signing
  team, bundle prefix, update feed.
- **Sentry is opt-in by configuration.** Upstream's DSN is gone. With no DSN, Sentry is
  never started and the consent prompt is never shown.
- **Sparkle** feed points at this fork, with automatic checks and system profiling turned
  off. Sparkle is still 1.x (see section 12).
- **A shared `SelfControl` scheme with a test action.** The unit tests couldn't be run
  from the command line before.
- Restored the Turkish preferences strings that upstream #735 deleted by accident.

## 2. Fork identity and isolation from the official app

Commit: `b741c05`

Upstream hard-codes `org.eyebeam.*` everywhere. A second build on the same Mac (this
fork, or any contributor build) shared the hosts-file markers, pf anchor, pf token,
settings file and notifications with the official app, so either app could read,
overwrite or **clear the other's block**.

Everything that identifies the app on a Mac now comes from **one build setting**,
`SC_BUNDLE_PREFIX` in `Config/Base.xcconfig`, through `Shared/SCIdentity.h`:

- bundle IDs of the app, CLI, daemon, Killer and tests
- the daemon's launchd label and XPC Mach service
- Authorization Services right names
- the pf anchor, its `pf.conf` lines and the pfctl token file
- the `/etc/hosts` block markers
- the secured settings file name and the distributed notification names

To rename the project, change that one setting. Upstream could adopt the same pattern and
keep `org.eyebeam.SelfControl` as its value.

Also:

- **Legacy (1.x–3.x) migration is disabled** (`SCLegacyMigrationEnabled = NO` in
  `SCMigrationUtilities.m`). The fork never reads, copies or clears the official app's
  data.
- **The CLI no longer deletes the official helper binary**, and SelfControl Killer only
  inspects and clears this fork's resources.

## 3. Helper daemon: SMAppService instead of SMJobBless

Commits: `833efca`, `415818c`, `68da23e` (and the uncommitted follow-up described below)

**Why:** upstream calls `SMJobRemove` + `SMJobBless` at the start of **every** block. That
asks the user to "install a helper" each time and causes the launchd errors in upstream
issues #790, #914, #944, #280, #500, #806, #827, #826, #785 and #732. `SMJobBless` has been
deprecated since macOS 13, and it only accepts an app signed with the Team ID pinned in
`SMAuthorizedClients` (Charlie Stigler's). So no contributor build could ever install the
helper (see also upstream PR #929).

**What changed:**

- The launchd plist is generated at build time
  (`SelfControlDaemon/generate-launchd-plist.sh`) into
  `Contents/Library/LaunchDaemons/<prefix>.daemon.plist`, and registered once with
  `SMAppService.daemon(plistName:)` (`Shared/SCXPCClient.m`, `installDaemon:`).
- The first time, macOS asks the user to allow the helper in **System Settings > General >
  Login Items & Extensions**. The app opens that pane and shows error 502 with
  instructions.
- Under SMAppService a daemon can't unregister itself, so **when idle with no block it
  exits cleanly**. `KeepAlive {SuccessfulExit=false}` restarts it only after a crash.
  `RunAtLoad` plus the Mach service bring it back at boot or on demand.
- **XPC peer checks** use `-[NSXPCConnection setCodeSigningRequirement:]` in both
  directions, replacing the private `auditToken` API and the hard-coded upstream team.
  The requirement is pinned to `DEVELOPMENT_TEAM` when one is set.
- **Registered isn't the same as running.** Found in VM testing: after the app bundle is
  replaced (an update), SMAppService can report the daemon as enabled while launchd can't
  start it. A plain XPC call then waits forever, with no reply and no error.
  - The app and CLI now **health-check** the daemon (asking for its version, with an
    8-second timeout) and re-register it when it doesn't answer or is outdated.
  - The CLI's `start` gives up after 120 s instead of hanging.
  - The app's launch check (which re-registers the daemon when a block is running but the
    daemon is gone) uses the same timeout. Before, a dead daemon could leave a block in
    place forever.
- New CLI command **`selfcontrol-cli install-helper`** (run with sudo). It registers the
  helper without starting a block and exits 0 when it's running, or 75 when macOS needs a
  restart first (see section 6).

## 4. Security fix: any process could end a block

Commits: `0a5e081`, `f03c72c`. Reported upstream as **#946**, with a separate
Intel-compatible fix on branch `fix/settings-notification-hardening`.

`SCSettings` passed values between processes through an unauthenticated
`NSDistributedNotification`, and the **root daemon applied incoming values** to the secured
settings and saved them. Any process running as the user, with no admin rights, could post
`BlockIsRunning = NO` or a past `BlockEndDate`, and the daemon's next checkup removed the
block. (The unit test `testModernBlockDetection` did exactly that by accident and cleared a
real block on a developer machine.)

- The root daemon no longer observes settings notifications at all.
- Non-root readers no longer apply the values carried in a notification (anyone can forge
  them). A notification only triggers a re-read of the root-owned settings file.
- Only root broadcasts, decided by `geteuid()` instead of a settable property.
- `TESTING` builds never send or observe distributed notifications and never read the real
  settings file.

`Tools/VM/vm-test-block.sh` checks this on every run: it forges the notification from an
unprivileged process and verifies that the block survives.

## 5. Bug fixes

| Fix | Commit | Upstream |
|---|---|---|
| `updateBlocklist` passed `AllowLocalNetworks` and `EvaluateCommonSubdomains` in each other's places, so sites added mid-block got the wrong options | `3487d8f` | PR **#947** |
| `updateBlockEndDate` replied with an error for an invalid date but didn't `return`: it saved the rejected date, so the extend-only path could **shorten** a block (and replied and unlocked twice) | `3487d8f` | PR **#947** |
| When a block ended, the pf rules stayed loaded in the kernel anchor (inert, but stale) | `6b4c157` | not yet offered |
| The app crashed at launch when signed ad-hoc (see section 6) | `ff6aea7` | fork-only |
| SelfControl Killer didn't declare its dependency on its helper, so it couldn't be built alone | `93b71a0` | not yet offered |
| The daemon's Info.plist was copied into the app's Resources as a stray file | `716fd3b` | not yet offered |

## 6. Code signing without a paid Apple Developer account

Commits: `f03c72c`, `ff6aea7`, `68da23e`

The fork's maintainer has no paid Apple Developer account, so builds are signed
**ad-hoc** ("Sign to Run Locally"). Everything in `Config/Base.xcconfig` adapts to whether
`DEVELOPMENT_TEAM` is set:

| | Ad-hoc (no team) | With a team |
|---|---|---|
| Hardened runtime / library validation | off | on (needed for notarization) |
| XPC peer check | bundle identifier only (logs a warning) | identifier + team |
| Helper registration | re-registered at every block start (never during a block) | registered once, health-checked |
| After installing a new build | the helper may need **one restart** (error 503 explains it) | works immediately |

Why the differences:

- **Library validation:** an ad-hoc signature has no Team ID, so the hardened runtime's
  library validation rejected the app's own embedded `Sparkle.framework`, and the app
  crashed at launch.
- **Registration:** for ad-hoc apps macOS pins the helper's launch constraint to the exact
  binary that was registered, not to team + identifier. A new build therefore needs a
  fresh registration, and macOS only applies it after a restart. Re-registering an
  **unchanged** build works immediately.
- **After that restart, open the app once.** Until a newly installed bundle has been opened
  in the user's session, launchd can't resolve it for the helper (`copy_bundle_path ...
  0x6f` in the system log). Opening the app is enough. If a block is running and the helper
  is down, the app also re-registers it at launch (verified in the VM: a block left without
  its helper was recovered by opening the app). `Tools/VM/vm-deploy.sh` runs this whole
  sequence.
- Release builds no longer get the `get-task-allow` (debugger) entitlement.

## 7. Project layout (old path → new path)

Commits: `93b71a0`, `716fd3b`

Xcode's templates create one folder per target, named like the target, plus `Shared/`
for code several targets use. The repository now follows that. The Xcode groups mirror
the folders. **Target names** changed for consistency; **product names did not**
(`PRODUCT_NAME` is pinned), so the built files are the same as before.

| Upstream | Fork | Target (old → new) | Built as |
|---|---|---|---|
| root `*.m/*.h` of the app, `Info.plist` | `SelfControl/` | SelfControl | `SelfControl.app` |
| `Base.lproj`, `*.lproj`, icons, `Credits.rtf`, `dsa_pub.pem` | `SelfControl/Resources/` | | |
| `cli-main.m`, `selfcontrol-cli-Info.plist` | `SelfControlCLI/main.m`, `Info.plist` | selfcontrol-cli → **SelfControlCLI** | `selfcontrol-cli` |
| `Daemon/` | `SelfControlDaemon/` | selfcontrold → **SelfControlDaemon** | `selfcontrold` |
| `SelfControl Killer/` | `SelfControlKiller/` | SelfControl Killer → **SelfControlKiller** | `SelfControl Killer.app` |
| `SCKillerHelper/` | `SelfControlKillerHelper/` | SCKillerHelper → **SelfControlKillerHelper** | `SCKillerHelper` |
| `SelfControlTests/` | `SelfControlTests/` | SelfControlTests | |
| `Common/`, root shared files (`SCConstants`, `SCUIUtilities`, `NSString+IPAddress`, the prefix header) | `Shared/` (+ `Shared/Utility/`) | | |
| `Block Management/` | `Shared/BlockManagement/` | | |
| `ArgumentParser/` (submodule) | `Vendor/ArgumentParser/` | | |
| `Sparkle.framework` | `Vendor/Sparkle.framework` | | |
| `SCError.strings` | `Shared/Resources/SCError.xcstrings` | | |

The scheme `selfcontrold` is now `SelfControlDaemon`.

## 8. Resources: asset catalogs and String Catalogs

Commits: `e6eacc9`, `6c6fc7b`

- **App icons** for SelfControl and SelfControl Killer are `AppIcon` sets in
  `Assets.xcassets`. The Killer icon only had a 512 px image, so its other sizes are scaled
  from it.
- `NSAddTemplate.jpg` / `NSRemoveTemplate.jpg` were removed. They were 16 px JPEG copies of
  the **system** images with the same names, so the domain list's +/− buttons now use the
  native glyphs.
- The timer window shows `NSApplicationIcon` instead of a copy of the icon.
- Kept as plain files on purpose: `cheater-background.png` (set as the desktop picture,
  which needs a file URL) and `SelfControlBlocklist.icns` (the `.selfcontrol` document
  icon).
- **Translations are in String Catalogs**:
  - `Localizable`, `InfoPlist`, and one catalog per xib (`MainMenu`, `DomainList`,
    `TimerWindow`, `PreferencesGeneralViewController`,
    `PreferencesAdvancedViewController`), plus `SCError`.
  - Comments were kept. The English source text of the xib tables was taken from the Base
    xibs with `ibtool`.
  - **Verified:** all 99 compiled `.strings` tables in the built app are identical, key for
    key, to what upstream shipped.
  - Two translations that existed in the repo but were never added to the Xcode project
    now ship: Persian (`fa`, from #422) and the Chinese text of the Advanced preferences
    pane.
  - Left as-is: `Base.lproj` (xibs) and `da.lproj/FirstTime.xib`, which is a fully
    localized xib, not a strings table.

**Translators:** open the `.xcstrings` files in Xcode, or edit the JSON directly. One file
per table contains every language.

## 9. Intel build

The fork targets Apple Silicon. For this release, Intel users who can run macOS 14 or later
get a **separate, one-off Intel build** from the same code. macOS 26 is the last version
that supports Intel. The Intel build is not maintained going forward; anyone is welcome to
take it over.

- `Tools/Release/build-release.sh` builds `SelfControl-<version>-AppleSilicon.zip` and
  `SelfControl-<version>-Intel.zip`, and checks that every executable in each bundle has
  the right architecture.
- Only two things differ: `ARCHS` (`arm64` / `x86_64`) and the Sparkle feed. The Intel
  build reads `appcast-intel.xml`, so an Intel Mac is never offered an Apple Silicon
  update.
- The Intel build can be smoke-tested in an Apple Silicon VM under Rosetta:
  `SC_APP=… Tools/VM/vm-deploy.sh`.

## 10. Removed code and files

Commits: `93b71a0`, `0cb0bd8`

Found by checking what is actually built, imported and called:

- **Classes and methods never called:** `LaunchctlHelper`;
  `SCXPCClient.connected/isConnected`, `connectionIsActive`,
  `selfControlHelperToolPath(UTF8String)` (SMJobBless leftovers);
  `AppController.domainListWindowController` accessors;
  `TimerWindowController didEndSheet:…`;
  `PacketFilter appendRulesToCurrentBlockConfiguration:`;
  `ThunderbirdPreferenceParser +thunderbirdIsInstalled`.
- **Project references:** six references to `ArgumentParser.xcodeproj` and their 36 proxy
  objects (nothing linked it: the CLI compiles ArgumentParser's sources directly); about
  200 references to missing CocoaPods-era files (`… copy 3.h`); an unused `AppKit.framework`
  reference.
- **Files no target used:** `WhitelistScraper.h`, `FirstTime.rtf`, `TemplateIcon2x.png`,
  `SelfControl.entitlements` (not set on any target), stray root `.strings` duplicates,
  `ExtraStrings.strings`, `.gl/repository` (a GitLocalize config pointing at paths that
  never existed), and SelfControl Killer's `da`/`fr` files (not in its build).
- **Upstream release tooling** (`distribution-build.rb`, `config.yml`), which is tied to
  upstream's download server and signing key, replaced by `Tools/Release/build-release.sh`.

## 11. Testing in a VM

Starting a block, registering the helper, and editing `/etc/hosts` or pf are system-wide.
Running the unit tests on a real Mac once cleared a live block (that's how the security
issue in section 4 was found). So everything is tested in a throwaway macOS VM with
[Tart](https://github.com/cirruslabs/tart); see `Tools/VM/README.md`.

- `vm-deploy.sh` builds, installs and registers the helper (restarting the VM if macOS
  asks for it).
- `vm-test-block.sh [--reboot]` runs the end-to-end check, 21 checks against `example.com`
  only:
  - the block starts (hosts entries, pf rules, the site is unreachable, the daemon is up)
  - it survives a forged settings notification
  - it survives a reboot
  - it ends on time and cleans up hosts and pf
  - the daemon exits when idle
- `vm-unit-tests.sh` runs the XCTest bundle inside the VM.

## 12. Known limitations

- **Not notarized.** Without a paid Apple Developer account, users must allow the app in
  System Settings > Privacy & Security the first time, and an updated build may need one
  restart for its helper (section 6).
- **Sparkle 1.x and its DSA key are still in place.** Moving to Sparkle 2 (SPM, EdDSA) is
  planned before any public release.
- `AllowlistScraper` still uses the deprecated synchronous `NSURLConnection`.
- Blocking relies on `/etc/hosts` and pf, so browsers using DNS-over-HTTPS or iCloud
  Private Relay can bypass the hosts entries. This is the leading theory for the open
  "site still loads in Safari" reports; see `Documentation/PermanentBlockDesign.md`,
  section 8.

## 13. What was offered upstream

To keep upstream's Intel and older-macOS support, fixes go upstream on branches based on
upstream `master`, never with this fork's modernization:

- Issue **#946**: the settings-notification vulnerability (section 4), with a fix on branch
  `fix/settings-notification-hardening`
- PR **#947**: the two `SCDaemonBlockMethods` fixes (section 5)

Other fixes in section 5 marked "not yet offered" can be ported the same way.

## 14. New: DNS filter, permanent block, blocklist subscriptions

Design and decisions: `Documentation/PermanentBlockDesign.md`.

- **Local DNS filter** (`SelfControlDaemon/DNSFilter/`). While a block is active, the daemon
  answers DNS on `127.0.0.1:53` and points the Mac's DNS at it (restoring the previous
  servers afterwards, also after a crash). A blocked domain covers **every subdomain**, which
  `/etc/hosts` can't do; that was the cause of sites staying reachable through links to
  other subdomains. pf rules in a separate anchor (`<prefix>.dns`) stop apps from querying
  other DNS servers directly. Lookups cost the same for 100 or millions of domains
  (`Shared/Blocklist/SCDomainSet`: sorted 64-bit hashes, 8 bytes per domain).
- **Permanent block** (`SelfControlDaemon/Permanent/SCPermanentBlock`): a block with no end
  date, fed by the user's own domains and by subscribed lists (https:// or file://; hosts,
  plain and AdBlock formats) that the daemon updates daily and validates before applying.
  Protected domains (Apple, GitHub, user additions) are never blocked.
- **Weakening is possible but slow**: unblocking, unsubscribing and protecting live in a
  window reachable only from Settings > Advanced, behind a 30-second wait and a 40-character
  code to retype (`SelfControl/Permanent/SCChallengeSheet`). SelfControl Killer remains the
  emergency exit and ends everything, the permanent block included.
- **Optional iCloud Private Relay block** (off by default, explained before enabling).
- CLI: `selfcontrol-cli permanent [--enable --update --subscribe --unsubscribe --block
  --unblock --protect --unprotect --stoprelay --allowrelay]`.
- VM tests: `Tools/VM/vm-test-block.sh` (now also checks the DNS filter, a daemon kill and pf
  after reboot), `vm-test-permanent.sh`, `vm-test-killer.sh`.

## 15. Privacy: blocked domains never leave the user's control

Blocklists can be very personal. The fork makes sure they don't leak:

- The main and timer windows show only a count ("Blocking 103 sites"), never a domain.
  The new windows show counts, list URLs and dates only.
- Logs (system log, Killer log) and crash reports never contain blocked domains.
- The DNS filter never logs queried names.
