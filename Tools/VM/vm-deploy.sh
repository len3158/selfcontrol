#!/bin/zsh
# Build a Release Heimdall.app and install it into the VM's /Applications.
# Usage: Tools/VM/vm-deploy.sh [vm-name]
#        SC_APP=/path/to/Heimdall.app Tools/VM/vm-deploy.sh [vm-name]   (install a prebuilt app,
#        e.g. the Intel build from Tools/Release/build-release.sh; the VM needs Rosetta for it)
source "${0:A:h}/common.sh"

REPO="${0:A:h:h:h}"
DERIVED="${DERIVED_DATA:-$REPO/build/vm-DerivedData}"

if [[ -n "${SC_APP:-}" ]]; then
  APP_DIR="${SC_APP:h}"
  info "installing prebuilt $SC_APP ($(lipo -archs "$SC_APP/Contents/MacOS/Heimdall"))"
else
  info "building Release"
  xcodebuild -project "$REPO/SelfControl.xcodeproj" -scheme SelfControl -configuration Release \
    -derivedDataPath "$DERIVED" build -quiet
  APP_DIR="$DERIVED/Build/Products/Release"
fi
TARBALL="$(mktemp -t selfcontrol-app).tgz"
tar -C "$APP_DIR" -czf "$TARBALL" Heimdall.app

info "installing into $VM_NAME"
vm_copy "$TARBALL" /tmp/SelfControl.tgz
rm -f "$TARBALL"
vm 'cd /tmp && rm -rf Heimdall.app && tar -xzf SelfControl.tgz \
    && sudo rm -rf /Applications/Heimdall.app && sudo rm -rf /Applications/SelfControl.app && sudo mv Heimdall.app /Applications/ \
    && /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Heimdall.app'

# Open the app once, as a user would after installing it: that registers the new bundle
# with LaunchServices in the user's session. Without it launchd can't resolve the bundle
# for the daemon ("copy_bundle_path ... 0x6f").
vm 'open -g /Applications/Heimdall.app; sleep 6; pkill -x Heimdall; true'

# Register the new build's helper. With ad-hoc signing macOS keeps the previous build's
# launch constraint until a restart (install-helper exits 75 in that case), so reboot.
set +e
vm "sudo /Applications/Heimdall.app/Contents/MacOS/selfcontrol-cli install-helper" 2>&1 | grep -E "INFO|ERROR" | cut -c1-200
HELPER_STATUS=${pipestatus[1]}
set -e
if (( HELPER_STATUS == 75 )); then
  info "restarting the VM so macOS starts the new helper"
  vm 'sudo shutdown -r now' >/dev/null 2>&1 || true
  sleep 20
  VM_IP="$(tart ip "$VM_NAME" --wait 300 --resolver "${TART_IP_RESOLVER:-dhcp}")"
  for _ in {1..60}; do vm true 2>/dev/null && break; sleep 5; done
  sleep 10
  # After the restart, launchd only resolves the new bundle once the app has been opened
  # in the user's session (until then: "copy_bundle_path ... 0x6f"), so open it again and
  # re-register; re-registering an unchanged build takes effect immediately.
  vm 'open -g /Applications/Heimdall.app; sleep 6; pkill -x Heimdall; true'
  vm "sudo /Applications/Heimdall.app/Contents/MacOS/selfcontrol-cli install-helper" 2>&1 | grep -E "INFO|ERROR" | cut -c1-200 || true
elif (( HELPER_STATUS != 0 )); then
  fail "install-helper failed (exit $HELPER_STATUS)"; exit 1
fi
vm "sudo launchctl print system/$PREFIX.daemon 2>/dev/null | grep -q 'state = running'" \
  && pass "helper daemon running" || { fail "helper daemon not running"; exit 1; }
pass "installed $(vm 'defaults read /Applications/Heimdall.app/Contents/Info.plist CFBundleIdentifier')"
