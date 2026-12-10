# Permanent block and blocklist subscriptions: design

**Status: decided by the maintainer (2026-12-09), not built yet.** It replaces the first
proposal (72-hour removal wait, emergency code), which was dropped.

Goal: a block that can run with **no end date**, fed by **blocklists the user subscribes
to** and updated daily, that also covers **every subdomain** of a blocked domain. The
first use case is adult content, but the app stays general: users choose their own lists.

Fixed constraints:

- Timed blocks keep working as they do now.
- No paid Apple Developer account, so no Network Extension or System Extension.
- NextDNS (or any other DNS service) stays an optional, separate layer.
- Never visit a blocked site to test. Only list files are downloaded, and tests use
  `example.com`-style domains.
- Never show or log a user's blocked domains where they could leak: the UI shows only
  counts (already done), and logs, crash reports and docs never contain them.
- Test in the VM (`Tools/VM/`) first.

## 1. Why the hosts file isn't enough

1. **Wildcard subdomains.** Some sites answer for *every* subdomain
   (`anything.site.example` resolves). `/etc/hosts` only blocks exact names, so a link to
   any other subdomain loads. This is the confirmed cause of a site that stayed reachable
   from search results in Safari while its bare domain was blocked.
2. **Stale IP rules.** pf rules are computed from DNS once, when a block starts. During a
   weeks-long block, the addresses of CDN-hosted sites change.
3. **Scale.** Subscribed lists reach hundreds of thousands to millions of entries. A hosts
   file that size slows every name lookup on the Mac.

## 2. Enforcement: a local DNS filter in the daemon (Pi-hole style)

While any block is active, the root daemon runs a small DNS server on `127.0.0.1:53`
(UDP and TCP) and points the Mac's DNS setting at it. It restores the previous setting
when blocking stops, and at every daemon start if it finds its own setting left behind.

- **Blocked names, including every subdomain,** get `0.0.0.0` / `::` (or NXDOMAIN).
- **Everything else** is forwarded to the user's previous resolvers, or optionally to an
  encrypted DNS service (DNS over HTTPS) to keep allowed lookups private.
- **Lookup cost doesn't depend on list size.** All blocked domains live in one hash set.
  A query for `a.b.site.com` checks `a.b.site.com`, `b.site.com`, `site.com` and `com`,
  about 4 lookups whether the list has 100 or 5,000,000 entries. Memory is roughly 50–80
  bytes per domain, so about 50–80 MB for a million. A compact sorted array can replace
  the hash set later if that matters.
- **No bypass through other DNS servers:** pf blocks outgoing DNS (UDP/TCP 53 and DNS over
  TLS on 853) from everything except the daemon.
- **Encrypted DNS in browsers** (Chrome / Edge / Firefox "Secure DNS") skips any local
  DNS. Mitigations: pf blocks the well-known DNS-over-HTTPS endpoints (a maintained list),
  and Chrome/Firefox policies that turn Secure DNS off are offered. Safari has no
  in-browser DNS over HTTPS.
- The existing hosts-file and pf-IP blocking stays for timed blocks, as a second layer.

## 3. iCloud Private Relay (optional, off by default)

Apple lets networks turn Private Relay off by making `mask.icloud.com` and
`mask-h2.icloud.com` fail to resolve; Safari then shows "Private Relay is turned off for
this network". The filter can do this, so Private Relay can't route around the block.

The option is **off by default**, and enabling it shows this explanation:

> Private Relay hides your IP address from websites and hides the sites you visit from
> your internet provider. While this option is on, Safari connects directly instead:
> websites see your IP address and your provider can see which sites you look up. Pages
> stay encrypted (HTTPS). This only applies while a block is active.

## 4. Blocklists

- **Sources:** any number of list URLs added by the user, plus domains added by hand.
- **Formats** (the ones Pi-hole's "gravity" accepts):
  - hosts format: `0.0.0.0 domain` or `127.0.0.1 domain`
  - plain domain lists: one domain per line
  - AdBlock-style: `||domain^`
  - comments (`#`, `!`) and blank lines are ignored; invalid lines are counted and skipped
- **Updates:** the daemon fetches each list **once a day** in the background (with random
  jitter) and at boot if the last update is older than a day. The app never downloads
  lists itself.
- **Validation before applying:** an update is rejected, and the previous copy kept, if
  any of these hold:
  - the download fails, is empty, or times out
  - fewer than ~90 % of non-comment lines parse
  - it shrinks or grows by more than a set factor from the last good copy
  - it would block a protected domain (section 6)
- **Storage:** each list's last good copy is kept on disk (root-owned) with its SHA-256
  and update time, so the filter works offline and after a reboot.

## 5. Blocks: timer or permanent

- The main window's slider goes from a few minutes up to 24 hours, as today.
- A **Permanent** button starts a block with no end date. It asks for a typed
  confirmation first.
- A permanent block covers the user's subscribed lists and manual domains, and survives
  restarts (the daemon re-applies it at boot).
- There's no stop button. The ways out are deliberately slow (section 7).

## 6. Protected domains

A built-in set that's never blocked, so a bad list can't break the Mac or the way out:
Apple (`apple.com`, `icloud.com`, `mzstatic.com`, software update), the list sources' own
hosts, and `github.com`. The user can add more (bank, email, work tools). Protection
covers the exact name and its subdomains.

## 7. Removing things: possible, but hard on purpose

Honest mistakes happen, so removal must be possible, but it must never be a quick impulse.

- Removing a domain or a list from an active block lives in a **buried settings pane**
  (not in the main window or menus), reached through several steps.
- Each removal requires a **challenge** first: for example, retyping a long random text
  exactly, solving a puzzle, or waiting through a countdown. The exact challenge is part
  of the UI work.
- Once the challenge is passed, the removal is immediate: the domain resolves normally
  again. A removed domain stays removed even if a subscribed list contains it.
- **SelfControl Killer stays** as the emergency exit for people who are truly stuck. It
  needs an admin password and removes everything, the permanent block included. It's
  shipped as a separate app, not inside the main window.

- **A 24-hour trial for anything new.** A list you subscribe to, or a domain you add by
  hand, can be removed **without the challenge** for 24 hours after it's added: a list
  that blocks far too much, or a typo, is a setup mistake, not an impulse. The trial ends
  early with **Commit now**, and the daemon (not the app) refuses trial removals once
  it's over. Removing a domain during its trial just takes it off your own list; a list
  that contains it still blocks it.
- **Check a site** answers whether one name is blocked and by which list (or that it's
  protected / unblocked by you), without ever showing a list's contents. It's the way to
  find a false positive during the trial.

An admin of the Mac can always undo the block by hand (stop the daemon, edit settings).
The goal is to make undoing it slow and deliberate, not impossible.

## 8. Build order

1. Daemon: list parsing (3 formats), the domain set, storage, and daily updates with
   validation. Unit tests use fixture lists only.
2. Daemon: the DNS filter (server, forwarding, wildcard matching), switching the system DNS
   on and off, and pf rules against DNS bypass. Tested in the VM with `example.com`
   subdomains.
3. Permanent block in the daemon and CLI (`start --permanent`, list management, status).
4. UI: Permanent button, list subscriptions, buried removal pane with the challenge, and
   the Private Relay option with its explanation.
5. Interface refresh (Liquid Glass) and a new icon.
6. VM end-to-end tests:
   - wildcard subdomains blocked
   - DNS bypass attempts fail
   - survives reboots
   - a bad list update is rejected
   - Killer recovery works
