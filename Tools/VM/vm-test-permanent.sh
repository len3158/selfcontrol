#!/bin/zsh
# Permanent block + blocklist subscription test inside a Tart VM.
#
# Subscribes to a made-up list file inside the VM and checks, with reserved example.* domains
# only:
#   - a subscribed list blocks its domains and all their subdomains
#   - protected domains (apple.com) are never blocked, even if a list contains them
#   - domains added / removed by hand
#   - a bad list update is rejected and the previous copy kept
#   - the permanent block survives a reboot
#   - the 24-hour trial: new domains/lists removable without the challenge until committed
#   - SelfControl Killer ends it and restores DNS
# Usage: Tools/VM/vm-test-permanent.sh [vm-name] [--reboot]
source "${0:A:h}/common.sh"

DO_REBOOT=0
[[ "${2:-}" == "--reboot" ]] && DO_REBOOT=1
CLI=/Applications/Heimdall.app/Contents/MacOS/selfcontrol-cli
# A local list file (file://): macOS won't trust a test HTTPS certificate over SSH, and the
# app keeps full certificate checks for https:// sources.
LIST_URL="file:///tmp/sclists/list.txt"

resolves_to() { vm "dscacheutil -q host -a name $1 2>/dev/null | awk '/^ip_address/ {print \$2; exit}'"; }
blocked()     { [[ "$(resolves_to $1)" == "0.0.0.0" ]]; }
perm()        { vm "sudo $CLI permanent $* 2>&1"; }
status_json() { vm "$CLI permanent 2>/dev/null"; }

# A list mixing formats; apple.com is protected and must stay reachable anyway.
good_list() { cat <<'EOF'
# test list (made-up / reserved domains only)
0.0.0.0 example.net
||blocked-adblock.example.com^
plain-entry.example.com
0.0.0.0 apple.com
EOF
}

info "precondition: no permanent block"
vm "test ! -e /usr/local/etc/$PREFIX.permanent-enabled" || { fail "a permanent block is already on in the VM (run the Killer test to clear it)"; exit 1; }

info "writing the test list in the VM"
vm 'mkdir -p /tmp/sclists'
good_list | vm "cat > /tmp/sclists/list.txt"

info "turning on the permanent block with the list subscribed"
OUT="$(perm --enable --subscribe $LIST_URL)"
print -r -- "$OUT" | grep -q '"enabled" : true' && pass "permanent block on" || { fail "permanent block not on"; print -r -- "$OUT" | tail -5; exit 1; }
# 4 entries are stored; apple.com stays in the list but is never blocked (protected)
print -r -- "$OUT" | grep -q '"count" : 4' && pass "list fetched (4 entries)" || fail "list not fetched: $(print -r -- "$OUT" | grep -E 'lastError|count')"
sleep 3

check_permanent() {
  local when="$1"
  blocked "zz$RANDOM.sub.example.net"            && pass "$when: list domain blocked, with any subdomain" || fail "$when: list domain not blocked"
  blocked "blocked-adblock.example.com"           && pass "$when: AdBlock-format entry blocked"            || fail "$when: AdBlock entry not blocked"
  if (( PLAIN_REMOVED )); then
    blocked "plain-entry.example.com"             && fail "$when: entry removed by hand blocked again"     || pass "$when: entry removed by hand stays unblocked"
  else
    blocked "plain-entry.example.com"             && pass "$when: plain-format entry blocked"              || fail "$when: plain entry not blocked"
  fi
  blocked "www.apple.com"                         && fail "$when: protected apple.com blocked"             || pass "$when: protected apple.com not blocked"
  blocked "example.com"                           && fail "$when: unlisted parent domain blocked"          || pass "$when: unlisted parent domain not blocked"
  if host_blocks_direct_dns; then
    info "$when: skipped the direct-DNS check (the VM can't reach outside DNS servers, so it can't tell)"
  else
    vm "dig +time=3 +tries=1 +short A example.org @1.1.1.1 | grep -qE '^[0-9.]+\$'" && fail "$when: direct DNS bypass possible" || pass "$when: direct DNS bypass blocked"
  fi
}
PLAIN_REMOVED=0
check_permanent "after enabling"

info "iCloud Private Relay option"
blocked "mask.icloud.com" && fail "Private Relay blocked while the option is off" || pass "Private Relay untouched while the option is off"
perm --stoprelay >/dev/null
sleep 2
blocked "mask.icloud.com"    && pass "option on: Private Relay names don't resolve" || fail "option on: Private Relay still resolves"
blocked "mask-h2.icloud.com" && pass "option on: second relay name doesn't resolve" || fail "option on: mask-h2 still resolves"
blocked "www.icloud.com"     && fail "option on: rest of icloud.com blocked"         || pass "option on: rest of icloud.com still resolves"
perm --allowrelay >/dev/null
sleep 2
blocked "mask.icloud.com" && fail "option off: Private Relay still blocked" || pass "option off: Private Relay resolves again"

info "adding and removing a domain by hand"
perm --block example.org >/dev/null
sleep 2
blocked "deep.example.org" && pass "manually added domain blocked" || fail "manually added domain not blocked"
perm --unblock example.org >/dev/null
sleep 2
blocked "deep.example.org" && fail "removed domain still blocked" || pass "removed domain unblocked"
perm --unblock plain-entry.example.com >/dev/null
sleep 2
blocked "plain-entry.example.com" && fail "domain removed from a list still blocked" || pass "domain removed from a list unblocked (stays removed)"
PLAIN_REMOVED=1

info "24-hour trial: new domains and lists can be removed without the challenge"
check_json() { vm "$CLI permanent --check $1 2>/dev/null"; }
check_json typo.example.com | grep -q '"notBlocked"' && pass "check: unlisted domain reported not blocked" || fail "check: $(check_json typo.example.com)"
check_json www.apple.com | grep -q '"protected"' && pass "check: protected domain reported protected" || fail "check: protected not reported"
check_json zz.sub.example.net | grep -q "list.txt" && pass "check: list domain reported with its list" || fail "check: list not named"
perm --block typo.example.com >/dev/null
sleep 2
blocked "typo.example.com" && pass "typo domain blocked" || fail "typo domain not blocked"
status_json | grep -q '"manualOnTrialCount" : 1' && pass "new domain is on trial" || fail "new domain not on trial"
check_json typo.example.com | grep -q '"your domains"' && pass "check: reported as your domain" || fail "check: not reported as your domain"
perm --trialremove typo.example.com >/dev/null
sleep 2
blocked "typo.example.com" && fail "trial removal didn't unblock" || pass "domain removed during its trial, no challenge"
status_json | grep -q '"manualOnTrialCount" : 0' && pass "nothing left on trial" || fail "trial count wrong"
perm --block committed.example.com >/dev/null
perm --commit committed.example.com >/dev/null
OUT="$(perm --trialremove committed.example.com || true)"
print -r -- "$OUT" | grep -qi "trial is over" && pass "committed domain refuses trial removal" || fail "committed domain removed without the challenge: $OUT"
blocked "committed.example.com" && pass "committed domain still blocked" || fail "committed domain unblocked"

print -r -- "0.0.0.0 second.example.com" | vm "cat > /tmp/sclists/list2.txt"
perm --subscribe file:///tmp/sclists/list2.txt >/dev/null
sleep 2
blocked "second.example.com" && pass "second list applied" || fail "second list not applied"
status_json | grep -c '"trialEndsAt"' | grep -qx 2 && pass "both lists on trial" || fail "lists not on trial: $(status_json | grep -c trialEndsAt)"
perm --trialunsubscribe file:///tmp/sclists/list2.txt >/dev/null
sleep 2
blocked "second.example.com" && fail "list removed during trial still blocks" || pass "list removed during its trial, no challenge"
perm --commitlist $LIST_URL >/dev/null
OUT="$(perm --trialunsubscribe $LIST_URL || true)"
print -r -- "$OUT" | grep -qi "trial is over" && pass "committed list refuses trial removal" || fail "committed list removed: $OUT"
blocked "a.example.net" && pass "committed list still applied" || fail "committed list lost"

info "a bad list update must be rejected"
vm "printf 'garbage line one\ngarbage line two\n<html>not a list</html>\nexample.net\n' > /tmp/sclists/list.txt"
OUT="$(perm --update)"
print -r -- "$OUT" | grep -q '"lastError"' && pass "bad update rejected ($(print -r -- "$OUT" | grep lastError | sed 's/^ *//'))" || fail "bad update not rejected"
blocked "a.example.net" && pass "previous copy still applied" || fail "previous copy lost"
good_list | vm "cat > /tmp/sclists/list.txt"

info "status never contains domains"
status_json | grep -qiE 'example\.(net|com|org)"|apple\.com"' && fail "status leaks domains" || pass "status has no domains"

if (( DO_REBOOT )); then
  info "rebooting the VM"
  vm 'sudo shutdown -r now' >/dev/null 2>&1 || true
  sleep 20
  VM_IP="$(tart ip "$VM_NAME" --wait 300 --resolver "${TART_IP_RESOLVER:-dhcp}")"
  # the VM boots from a USB disk: wait until SSH answers reliably and the helper is up
  for _ in {1..90}; do vm "pgrep -x selfcontrold >/dev/null" 2>/dev/null && break; sleep 5; done
  sleep 20
  check_permanent "after reboot"
fi

info "SelfControl Killer must end the permanent block"
Tools_dir="${0:A:h}"
vm 'SERIAL=$(ioreg -c IOPlatformExpertDevice -d 2 | awk -F\" "/IOPlatformSerialNumber/ {print \$4}");
    NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ); DESC=$(date -u -j -f %Y-%m-%dT%H:%M:%SZ "$NOW" "+%Y-%m-%d %H:%M:%S +0000");
    KEY=$(printf "%s" "SelfControlKillerKey${SERIAL}${DESC}" | shasum -a 1 | cut -d" " -f1);
    sudo "/Applications/Heimdall Killer.app/Contents/MacOS/SCKillerHelper" "$KEY" "$NOW" $(id -u) >/dev/null 2>&1; echo "helper exit $?"' >/dev/null
sleep 3
vm "test ! -e /usr/local/etc/$PREFIX.permanent-enabled && test ! -e /usr/local/etc/$PREFIX.permanent.plist" && pass "permanent block ended" || fail "permanent block still on"
blocked "a.example.net" && fail "list domain still blocked after Killer" || pass "list domain unblocked after Killer"
if host_blocks_direct_dns; then info "skipped 'direct DNS works again': the VM can't reach outside DNS servers"; else
vm "for i in 1 2 3; do dig +time=3 +tries=1 +short A example.org @1.1.1.1 | grep -qE '^[0-9.]+\$' && exit 0; sleep 3; done; exit 1" && pass "direct DNS works again" || fail "direct DNS still blocked"
fi
vm "grep -qiE 'example\.net|example\.org' /Library/Logs/$PREFIX.killer.log" && fail "Killer log contains domains" || pass "Killer log has no domains"

print
(( FAILURES == 0 )) && pass "ALL CHECKS PASSED" || fail "$FAILURES check(s) failed"
exit $(( FAILURES > 0 ))
