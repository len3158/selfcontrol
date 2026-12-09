#!/bin/zsh
# Build the unit-test bundle and run it inside the VM (no Xcode needed there):
# Xcode's XCTest runtime is copied over alongside the bundle.
# Usage: Tools/vm/vm-unit-tests.sh [vm-name]
source "${0:A:h}/common.sh"

REPO="${0:A:h:h:h}"
DERIVED="${DERIVED_DATA:-$REPO/build/vm-tests-DerivedData}"   # separate from vm-deploy: test builds add testing entitlements
PLAT="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"

info "building test bundle"
xcodebuild -project "$REPO/SelfControl.xcodeproj" -scheme SelfControl -configuration Release \
  -derivedDataPath "$DERIVED" build-for-testing -quiet

STAGE="$(mktemp -d)"
mkdir -p "$STAGE/xct/Frameworks"
cp -R "$PLAT/Library/Frameworks/"* "$PLAT/Library/PrivateFrameworks/"* "$PLAT/usr/lib/"*.dylib "$STAGE/xct/Frameworks/"
cp "$(xcode-select -p)/usr/bin/xctest" "$STAGE/xct/"
cp -R "$DERIVED/Build/Products/Release/SelfControlTests.xctest" "$STAGE/xct/"
tar -C "$STAGE" -czf "$STAGE/xct.tgz" xct

info "running in $VM_NAME"
vm_copy "$STAGE/xct.tgz" /tmp/xct.tgz
rm -rf "$STAGE"
vm 'cd /tmp && rm -rf xct && tar -xzf xct.tgz && cd xct \
    && DYLD_FRAMEWORK_PATH=/tmp/xct/Frameworks DYLD_LIBRARY_PATH=/tmp/xct/Frameworks ./xctest SelfControlTests.xctest' \
  2>&1 | grep -E "Test Case|Executed|error"
