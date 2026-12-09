#!/bin/zsh
# Build a Release SelfControl.app and install it into the VM's /Applications.
# Usage: Tools/VM/vm-deploy.sh [vm-name]
source "${0:A:h}/common.sh"

REPO="${0:A:h:h:h}"
DERIVED="${DERIVED_DATA:-$REPO/build/vm-DerivedData}"

info "building Release"
xcodebuild -project "$REPO/SelfControl.xcodeproj" -scheme SelfControl -configuration Release \
  -derivedDataPath "$DERIVED" build -quiet

APP_DIR="$DERIVED/Build/Products/Release"
TARBALL="$(mktemp -t selfcontrol-app).tgz"
tar -C "$APP_DIR" -czf "$TARBALL" SelfControl.app

info "installing into $VM_NAME"
vm_copy "$TARBALL" /tmp/SelfControl.tgz
rm -f "$TARBALL"
vm 'cd /tmp && rm -rf SelfControl.app && tar -xzf SelfControl.tgz \
    && sudo rm -rf /Applications/SelfControl.app && sudo mv SelfControl.app /Applications/ \
    && /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/SelfControl.app \
    && sudo killall backgroundtaskmanagementd 2>/dev/null; true'
# Replacing the bundle in place leaves backgroundtaskmanagementd with a stale reference to
# the old one: launchd then fails to start the daemon ("copy_bundle_path ... 0x6f") until a
# reboot. Restarting that service (it's on-demand) clears it; the next registration of the
# daemon (CLI start, or the app at launch) then works.
pass "installed $(vm 'defaults read /Applications/SelfControl.app/Contents/Info.plist CFBundleIdentifier')"
