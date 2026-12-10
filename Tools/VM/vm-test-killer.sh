#!/bin/zsh
# SelfControl Killer test inside a Tart VM. Only uses example.com.
# Starts a block, runs the Killer's root helper the way the Killer app does, and checks
# that everything is undone (block, hosts, pf, DNS filter) and that the Killer's log
# (written to ~/Documents and opened on screen) doesn't contain the blocked domain.
# Needs Heimdall Killer.app in the VM: Tools/VM/vm-deploy.sh installs only the main app,
# so this script copies the Killer built by Xcode into /Applications first.
# Usage: Tools/VM/vm-test-killer.sh [vm-name]
source "${0:A:h}/common.sh"

REPO="${0:A:h:h:h}"
CLI=/Applications/Heimdall.app/Contents/MacOS/selfcontrol-cli
KILLER_DIR="$REPO/build/vm-killer"
DOMAIN=example.com

info "building SelfControl Killer"
xcodebuild -project "$REPO/SelfControl.xcodeproj" -target SelfControlKiller -configuration Release \
  SYMROOT="$KILLER_DIR" build -quiet 2>&1 | grep -E " error:" || true
TARBALL="$(mktemp -t killer).tgz"
tar -C "$KILLER_DIR/Release" -czf "$TARBALL" "Heimdall Killer.app"
vm_copy "$TARBALL" /tmp/killer.tgz
rm -f "$TARBALL"
vm 'cd /tmp && rm -rf "Heimdall Killer.app" && tar -xzf killer.tgz && sudo rm -rf "/Applications/Heimdall Killer.app" && sudo mv "Heimdall Killer.app" /Applications/'
HELPER='/Applications/Heimdall Killer.app/Contents/MacOS/SCKillerHelper'

vm "cat > /tmp/sc-test.selfcontrol" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>HostBlacklist</key><array><string>$DOMAIN</string></array>
<key>BlockAsWhitelist</key><false/>
</dict></plist>
EOF

is_running() { vm "$CLI is-running 2>&1 | tail -1 | awk '{print \$NF}'"; }
if [[ "$(is_running)" == "YES" ]]; then fail "a block is already running in the VM; wait for it to end"; exit 1; fi

END="$(vm "date -u -v+60M +%Y-%m-%dT%H:%M:%SZ")"
info "starting a 60-minute block on $DOMAIN"
vm "sudo $CLI --uid \$(id -u) start --blocklist /tmp/sc-test.selfcontrol --enddate $END 2>&1" | grep -E "ERROR" && { fail "block did not start"; exit 1; }
sleep 5
[[ "$(is_running)" == "YES" ]] && pass "block running" || { fail "block not running"; exit 1; }
vm "test -e /usr/local/etc/$PREFIX.dns-backup.plist" && pass "DNS filter active (backup present)" || fail "DNS filter not active"

info "running the Killer's root helper (as Heimdall Killer.app does)"
# key = sha1("SelfControlKillerKey" + serial number + -[NSDate description]) for a date within 10 s
vm 'SERIAL=$(ioreg -c IOPlatformExpertDevice -d 2 | awk -F\" "/IOPlatformSerialNumber/ {print \$4}");
    NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ); DESC=$(date -u -j -f %Y-%m-%dT%H:%M:%SZ "$NOW" "+%Y-%m-%d %H:%M:%S +0000");
    KEY=$(printf "%s" "SelfControlKillerKey${SERIAL}${DESC}" | shasum -a 1 | cut -d" " -f1);
    sudo "'"$HELPER"'" "$KEY" "$NOW" $(id -u) >/dev/null 2>&1; echo "helper exit $?"'
sleep 3

[[ "$(is_running)" == "NO" ]] && pass "block cleared" || fail "block still running"
vm "grep -qF '[$PREFIX]' /etc/hosts" && fail "hosts block left behind" || pass "hosts block removed"
vm "sudo pfctl -a '$PREFIX' -sr 2>/dev/null | grep -q block" && fail "pf rules left behind" || pass "pf rules removed"
vm "test ! -e /usr/local/etc/$PREFIX.dns-backup.plist" && pass "DNS backup removed" || fail "DNS backup left behind"
vm "networksetup -listallnetworkservices | tail -n +2 | grep -v '^\*' | while read -r s; do networksetup -getdnsservers \"\$s\"; done | grep -qx 127.0.0.1" \
  && fail "system DNS still points at the filter" || pass "system DNS restored"
vm "sudo pfctl -a '$PREFIX.dns' -sr 2>/dev/null | grep -q block" && fail "DNS filter pf rules left behind" || pass "DNS filter pf rules removed"
if host_blocks_direct_dns; then
  info "skipped 'direct DNS works again': the VM can't reach outside DNS servers (a block runs on the host)"
else
  vm "dig +time=3 +tries=1 +short A example.org @1.1.1.1 | grep -qE '^[0-9.]+\$'" && pass "direct DNS works again" || fail "direct DNS still blocked"
fi

LOG="/Library/Logs/$PREFIX.killer.log"
vm "test -s $LOG" && pass "Killer log written" || fail "Killer log missing"
vm "grep -qi '$DOMAIN' $LOG" && fail "Killer log contains the blocked domain" || pass "Killer log doesn't contain the blocked domain"

print
(( FAILURES == 0 )) && pass "ALL CHECKS PASSED" || fail "$FAILURES check(s) failed"
exit $(( FAILURES > 0 ))
