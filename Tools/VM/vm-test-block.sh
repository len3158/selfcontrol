#!/bin/zsh
# End-to-end block test inside a Tart VM. Only uses example.com.
# Usage: Tools/VM/vm-test-block.sh [vm-name] [--reboot]
#   --reboot  also restart the VM mid-block and check the block is re-applied
source "${0:A:h}/common.sh"

DO_REBOOT=0
[[ "${2:-}" == "--reboot" ]] && DO_REBOOT=1

CLI=/Applications/Heimdall.app/Contents/MacOS/selfcontrol-cli
LABEL="$PREFIX.daemon"
ANCHOR="/etc/pf.anchors/$PREFIX"
DOMAIN=example.com
BLOCK_MINUTES=$(( DO_REBOOT ? 5 : 3 ))

vm "cat > /tmp/sc-test.selfcontrol" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>HostBlacklist</key><array><string>$DOMAIN</string></array>
<key>BlockAsWhitelist</key><false/>
</dict></plist>
EOF

# the CLI answers YES/NO through NSLog (stderr), so keep stderr and take the last word
is_running()   { vm "$CLI is-running 2>&1 | tail -1 | awk '{print \$NF}'"; }
# entries are "0.0.0.0<TAB>domain"
hosts_has()    { vm "grep -qE '^0\.0\.0\.0[[:space:]]+$DOMAIN\$' /etc/hosts && grep -qF '[$PREFIX]' /etc/hosts"; }
pf_has_rules() { vm "sudo pfctl -a '$PREFIX' -sr 2>/dev/null | grep -q block"; }
reachable()    { vm "curl -s -m 8 -o /dev/null https://$DOMAIN"; }
daemon_up()    { vm "sudo launchctl print system/$LABEL 2>/dev/null | grep -q 'state = running'"; }

# DNS filter (Documentation/PermanentBlockDesign.md section 2). RANDOM_SUB is a made-up
# subdomain: /etc/hosts can't block it, only the filter's wildcard matching can.
RANDOM_SUB="zz$RANDOM$RANDOM.sub.$DOMAIN"
OTHER=example.org   # never blocked; must keep resolving through the filter
resolves_to()   { vm "dscacheutil -q host -a name $1 2>/dev/null | awk '/^ip_address/ {print \$2; exit}'"; }
dns_redirected(){ vm "networksetup -listallnetworkservices | tail -n +2 | grep -v '^\*' | while read -r s; do networksetup -getdnsservers \"\$s\"; done | grep -qx 127.0.0.1"; }
direct_dns_ok() { vm "dig +time=3 +tries=1 +short A $OTHER @1.1.1.1 | grep -qE '^[0-9.]+\$'"; }   # as the normal user
# What a VPN does (NextDNS, ProtonVPN): hand mDNSResponder another DNS server. /etc/resolver
# does the same for one domain. Succeeds if www.iana.org resolves through 8.8.4.4.
resolver_bypass_ok() {
  vm "sudo mkdir -p /etc/resolver && echo 'nameserver 8.8.4.4' | sudo tee /etc/resolver/iana.org >/dev/null
      sudo dscacheutil -flushcache; sleep 2
      r=\$(dscacheutil -q host -a name www.iana.org 2>/dev/null | awk '/^ip_address/ {print \$2; exit}')
      sudo rm -f /etc/resolver/iana.org; sudo dscacheutil -flushcache
      [ -n \"\$r\" ] && [ \"\$r\" != 0.0.0.0 ]"
}

check_dns_filter() {
  local when="$1"
  [[ "$(resolves_to $RANDOM_SUB)" == "0.0.0.0" ]] && pass "$when: random subdomain of $DOMAIN blocked by the DNS filter" \
                                                    || fail "$when: random subdomain of $DOMAIN not blocked ($(resolves_to $RANDOM_SUB))"
  local other="$(resolves_to $OTHER)"
  [[ -n "$other" && "$other" != "0.0.0.0" ]] && pass "$when: unblocked names still resolve" || fail "$when: $OTHER doesn't resolve ($other)"
  dns_redirected && pass "$when: system DNS points at the filter" || fail "$when: system DNS not redirected"
if (( ! VM_OUTSIDE_DNS )); then info "skipped the direct-DNS checks: the VM can't reach outside DNS servers anyway"; else
  direct_dns_ok  && fail "$when: a normal user can query 1.1.1.1 directly (bypass)" || pass "$when: direct DNS to other servers is blocked"
  resolver_bypass_ok && fail "$when: a VPN-style resolver (/etc/resolver -> 8.8.4.4) goes around the filter" \
                     || pass "$when: a VPN-style resolver can't go around the filter"
fi
}

check_blocked() {
  local when="$1"
  [[ "$(is_running)" == "YES" ]] && pass "$when: CLI reports block running" || fail "$when: CLI does not report a block"
  hosts_has    && pass "$when: /etc/hosts has $DOMAIN inside our markers" || fail "$when: hosts entries missing"
  pf_has_rules && pass "$when: pf anchor $PREFIX has block rules"       || fail "$when: pf rules missing"
  vm "sudo pfctl -s info 2>/dev/null | grep -q 'Status: Enabled'" && pass "$when: pf is enabled" || fail "$when: pf is disabled (rules not enforced)"
  reachable    && fail "$when: $DOMAIN is still reachable"                || pass "$when: $DOMAIN is unreachable"
  daemon_up    && pass "$when: daemon running"                            || fail "$when: daemon not running"
}

info "precondition: no block running"
if [[ "$(is_running)" == "YES" ]]; then fail "a block is already running in the VM; wait for it to end"; exit 1; fi
if (( VM_OUTSIDE_DNS )); then
  resolver_bypass_ok && pass "control: without a block, the VPN-style resolver works" || fail "control: the VPN-style resolver doesn't work even without a block"
else info "the VM can't reach outside DNS servers (a block on the host?): direct-DNS checks will be skipped"; fi

END="$(vm "date -u -v+${BLOCK_MINUTES}M +%Y-%m-%dT%H:%M:%SZ")"
info "starting a ${BLOCK_MINUTES}-minute block on $DOMAIN (ends $END)"
OUT="$(vm "sudo $CLI --uid \$(id -u) start --blocklist /tmp/sc-test.selfcontrol --enddate $END 2>&1" || true)"
if print -r -- "$OUT" | grep -q "Code=502"; then
  fail "the helper needs approval: VM window > System Settings > General > Login Items & Extensions > Allow in the Background > SelfControl, then re-run"
  exit 2
fi
if print -r -- "$OUT" | grep -q "ERROR"; then
  print -r -- "$OUT" | grep ERROR | cut -c1-240
  fail "block did not start"; exit 1
fi
sleep 5
check_blocked "after start"
check_dns_filter "after start"

info "killing the daemon mid-block: launchd must restart it and the filter must come back"
vm "sudo pkill -9 -x selfcontrold" || true
sleep 15
daemon_up && pass "daemon restarted after being killed" || fail "daemon did not restart"
check_dns_filter "after daemon kill"

info "security (#946): forged settings notification from an unprivileged process"
vm "osascript -l JavaScript -e '
ObjC.import(\"Foundation\");
var c = \$.NSDistributedNotificationCenter.defaultCenter;
[[\"BlockIsRunning\", \$.NSNumber.numberWithBool(false)], [\"BlockEndDate\", \$.NSDate.distantPast]].forEach(function (kv) {
  var info = \$.NSDictionary.dictionaryWithObjectsForKeys(
    \$([kv[1], kv[0], \$.NSNumber.numberWithInt(999999), \$.NSDate.date]),
    \$([\"value\", \"key\", \"versionNumber\", \"date\"]));
  c.postNotificationNameObjectUserInfoOptions(\"$PREFIX.SCSettingsValueChanged\", \"forged\", info, 3);
});
\"posted\"'" >/dev/null
sleep 20
check_blocked "after forged notification"

if (( DO_REBOOT )); then
  info "rebooting the VM mid-block"
  vm 'sudo shutdown -r now' >/dev/null 2>&1 || true
  sleep 20
  VM_IP="$(tart ip "$VM_NAME" --wait 300 --resolver "${TART_IP_RESOLVER:-dhcp}")"
  for _ in {1..60}; do vm true 2>/dev/null && break; sleep 5; done
  sleep 20
  check_blocked "after reboot"
  check_dns_filter "after reboot"
fi

info "waiting for the block to end"
for _ in {1..120}; do
  [[ "$(is_running)" == "NO" ]] && break
  sleep 5
done
sleep 10
[[ "$(is_running)" == "NO" ]] && pass "block ended on time"            || fail "block still running after its end date"
hosts_has    && fail "hosts entries left behind"                       || pass "hosts entries removed"
pf_has_rules && fail "pf rules left behind"                            || pass "pf rules removed"
reachable    && pass "$DOMAIN reachable again"                         || fail "$DOMAIN still unreachable"
dns_redirected && fail "system DNS still points at the filter" || pass "system DNS restored"
vm "test ! -e /usr/local/etc/$PREFIX.dns-backup.plist" && pass "DNS backup removed" || fail "DNS backup left behind"
if (( VM_OUTSIDE_DNS )); then
direct_dns_ok  && pass "direct DNS works again" || fail "direct DNS still blocked"
resolver_bypass_ok && pass "VPN-style resolver works again" || fail "VPN-style resolver still blocked"
fi
r="$(resolves_to $RANDOM_SUB)"; [[ "$r" != "0.0.0.0" ]] && pass "subdomain no longer blocked" || fail "subdomain still blocked"

info "daemon should exit by itself when idle (up to ~3 min)"
for _ in {1..40}; do daemon_up || break; sleep 5; done
daemon_up && fail "daemon still running while idle" || pass "daemon exited when idle"

print
(( FAILURES == 0 )) && pass "ALL CHECKS PASSED" || fail "$FAILURES check(s) failed"
exit $(( FAILURES > 0 ))
