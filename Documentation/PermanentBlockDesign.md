# Permanent block: design proposal

**Status: proposal. Not implemented. Needs the maintainer's decisions (section 9) before any code is written.**

Goal (from the project handoff): a permanent block for adult content, with an
automatically updated blocklist, separate from SelfControl's normal timed
blocks. Personal use first.

Fixed constraints:

- Timed blocks must keep working exactly as they do now.
- No paid Apple Developer account, so no Network Extension or System Extension.
- NextDNS stays a separate, optional layer. The permanent block must not depend on it.
- Never fetch or visit adult sites, in code or in tests. Only the blocklist file is
  downloaded. Tests use `example.com`-style domains.
- Test in the VM (`Tools/VM/`) before installing anywhere else.
- Decided: new list entries become permanent immediately.

## 1. How it fits the existing code

What the code does today (verified by reading it on `feature/cleanup-of-issues`):

| Today | Problem for a permanent block |
|---|---|
| A single block with one `BlockEndDate` in the secured settings | There's no notion of a block without an end |
| `checkupBlock` calls `removeBlock` when the block expires **or** when the settings say no block is running | Either case would wipe everything, permanent entries included |
| `removeBlock` clears **all** of the pf anchor and the whole hosts section | Same problem |
| `BlockManager` resolves each domain and adds pf rules for every IP | Can't scale to tens of thousands of domains (one DNS lookup per domain, huge pf tables) |
| `checkBlockIntegrity` only checks that the markers exist | Rules deleted between the markers go unnoticed |
| The daemon exits when idle and no block is running | Nothing would re-check a permanent block |

So the permanent block is its own subsystem that sits **next to** the timed block
and shares only the daemon:

```
/etc/hosts
  ... user's own entries ...
  # BEGIN SELFCONTROL BLOCK [com.len3158.selfcontrol]      <- timed block (unchanged)
  ...
  # END SELFCONTROL BLOCK [com.len3158.selfcontrol]
  # BEGIN SELFCONTROL PERMANENT [com.len3158.selfcontrol]  <- new, never touched by timed blocks
  0.0.0.0 domain.example
  :: domain.example
  ...
  # END SELFCONTROL PERMANENT [com.len3158.selfcontrol]
```

- **Enforcement: hosts only** for the permanent list (no pf). It's cheap, scales, and is
  what the handoff suggested.
- **State: a separate root-owned file**, e.g.
  `/usr/local/etc/<prefix>.permanent.plist` (mode 0600). It isn't kept in the shared
  secured settings, which get copied around, synced and broadcast. It holds:
  `enabled`, `domains` (sorted set), `protected`, `sources` (URL, last good SHA-256,
  last update), `pendingRemovals`, `exceptions`, `emergencyCodeHash`,
  `emergencyRequestedAt`, `contentHash` (hash of the expected hosts section).
- **Daemon lifecycle:** while the permanent block is enabled the daemon never exits when
  idle. `RunAtLoad` (already set) re-applies it at every boot.
- **Timed blocks:** `removeBlock` and `checkupBlock` keep acting on the timed section and pf
  only. One-line rule: *nothing outside the permanent subsystem can write the permanent
  section.*

## 2. Turning it on

- A separate window or Preferences pane, not the main timer.
- Explicit warnings: what is blocked, that there is no "stop" button, what the emergency
  exit is, and that the Mac's admin can still undo it by hand (section 8).
- **Typed confirmation:** the user must type a sentence exactly, for example
  `I understand this block is permanent`.
- Then the **emergency code** is generated (section 6) and shown once.
- The daemon fetches and validates the first list *before* enabling. If that fails,
  nothing is enabled.

## 3. Automatic list updates (add-only)

- The root daemon downloads the list over HTTPS **at boot and every 24 h** (plus or minus
  random jitter). The app never downloads it.
- **Validation before applying anything.** The update is rejected, and the previous list
  kept, if any of these hold:
  - the HTTP status isn't 200, the download is empty, or it times out
  - fewer than ~90 % of non-comment lines parse as `0.0.0.0 host` / `host` entries
  - the size is outside sane bounds: under N entries, or growth over +50 % from the last
    good list ("suspiciously large")
  - its SHA-256 equals the last good one (a no-op, not an error)
- **Merge:** `domains = domains ∪ (new − protected − exceptions)`. Removals in the upstream
  list are ignored, because the list is add-only.
- **Write:** rebuild the permanent hosts section atomically (write a temp file, rename),
  record `contentHash`, flush the DNS cache.
- Each run logs one line: accepted/rejected, the reason, and counts.

## 4. Protected domains

- A built-in set the user can't remove: `apple.com`, `icloud.com`, `github.com`, and the
  update source's own host. Plus a user-editable list (bank, email, work tools).
- Matching covers the exact name **and its subdomains**.
- Protected domains can never enter the permanent list: they're filtered on every update
  and on manual add.
- Adding a protected domain is instant. *Removing* one from the user list goes through the
  same 72 h flow as a false positive (section 5), so it can't be used as an instant
  unblock.

## 5. False positives: removing one domain

1. The user requests removal of one domain.
2. A **72-hour wait** starts. The domain stays blocked meanwhile.
3. Between 72 h and 96 h the user must **confirm again**. If they don't, the request
   expires.
4. On confirmation only that domain is removed. It's added to `exceptions` so the next
   add-only update doesn't bring it back.

## 6. Emergency exit (disable entirely)

- When the block is enabled, the daemon generates a **long random code** (for example
  32 characters base32, about 160 bits). It's shown once. Only a **salted, slow hash**
  (PBKDF2-SHA256, high iteration count) is stored.
- The user is told to keep it away from the Mac (on paper, with a trusted person).
- Entering the correct code starts a **24-hour countdown**. When it ends, the permanent
  section is removed and the block is disabled. Wrong codes are rate-limited.
- The countdown shows in the UI. Cancelling it is instant.

## 7. Integrity

- Every check (about every 15 s, as today) compares a hash of the permanent hosts section
  with `contentHash`. On any difference, missing markers included, the daemon rewrites
  the section from its state file. This also fixes the "edited inside the markers" gap
  for the timed block (upstream PR #928 has a related fix that could be adapted).
- The existing `/etc/hosts` file watcher triggers an immediate check.

## 8. Known limits and hardening options

- **An admin of the Mac can still remove it**: edit `/etc/hosts` between checks, stop the
  daemon with `launchctl`, delete the state file, or delete the app. The aim, as in the
  handoff, is to make that slow and deliberate, not impossible.
- **Hosts-file blocking is bypassed by encrypted DNS.** Browsers that use their own DNS
  over HTTPS (Chrome "Secure DNS", Firefox DoH), **iCloud Private Relay** (Safari), VPNs
  and proxies may not consult `/etc/hosts`.
- **Wildcard subdomains bypass hosts blocking.** Some sites answer for *every* subdomain
  (`anything.site.example` resolves). `/etc/hosts` only blocks exact names, so a link to
  any other subdomain loads. Confirmed with DNS lookups for a site that stayed reachable
  from search results in Safari while the bare domain was blocked.
  Hardening options, each needing a decision:
  - Firefox: install `distribution/policies.json` with `DNSOverHTTPS.Enabled=false,
    Locked=true` (works without MDM).
  - Chrome: `DnsOverHttpsMode=off` is only enforced as a managed policy, which normally
    means MDM or a configuration profile.
  - iCloud Private Relay: can only be disabled by the user, or by a configuration profile
    on supervised Macs.
  - The truly robust fix is a Network Extension DNS proxy or content filter. That needs
    a paid Developer ID, so it's out of scope for now.
- **Wildcards:** hosts can't block `*.domain`. Lists usually enumerate the common
  subdomains. Missed subdomains are a known gap, unless the list source is per-subdomain
  or NextDNS is used on top.
- **Large hosts files:** tens of thousands of lines make `/etc/hosts` several MB. macOS
  handles this, but name lookups get slower. The chosen list's size will be measured in
  the VM before anything is enabled on a real Mac.

## 9. Decisions needed before building

1. **List source.** Candidates (license and size to be checked before use; only the list
   file is fetched): StevenBlack hosts (porn extension), HaGeZi NSFW, OISD NSFW, The Block
   List Project (porn). My suggestion: one source to start, chosen for licence clarity
   and a hosts/domains format.
2. **Exceptions after a removal:** should removed domains stay excepted forever (my
   proposal), or come back if the source re-adds them?
3. **Encrypted-DNS hardening:** do nothing for now, or ship the Firefox policy, or
   document it and leave it to the user?
4. **SelfControl Killer:** exclude it from the build entirely (handoff suggestion), or keep
   it but make it unable to touch the permanent block?
5. **UI placement:** a new Preferences tab, or a separate "Permanent block" window?
6. **Numbers:** 72 h / 96 h removal window, 24 h emergency countdown, 24 h update interval.
   Keep these?

## 10. Build order once approved

1. Daemon: permanent state file, hosts section, integrity check, lifecycle. Unit tests use
   fixture lists only.
2. Daemon: updater with validation, protected domains, exceptions, using a local test
   server in the VM.
3. CLI commands (`permanent status/enable/request-removal/confirm-removal/emergency`) for
   scripted VM tests.
4. App UI: enable flow with typed confirmation, emergency code display, removal requests.
5. VM end-to-end tests (extending `Tools/VM/vm-test-block.sh`), including reboot,
   tampering and a rejected bad update, all with harmless domains.
