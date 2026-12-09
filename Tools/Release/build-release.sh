#!/bin/zsh
# Build the release zips: one for Apple Silicon and one for Intel Macs.
#
# Usage: Tools/Release/build-release.sh [--arm64-only]
# Output: build/release/SelfControl-<version>-AppleSilicon.zip
#         build/release/SelfControl-<version>-Intel.zip
#
# Same code, two builds: only the processor architecture (ARCHS) and the Sparkle update
# feed differ. The Intel build is a one-off for Macs that can run macOS 14+ on Intel
# (macOS 26 is the last version that supports Intel). It gets its own feed
# (appcast-intel.xml), so Intel Macs are never offered an Apple Silicon update.
#
# Signing: whatever Config/Base.xcconfig + Config/Local.xcconfig say. Without an Apple
# Developer team the builds are ad-hoc signed and NOT notarized: people have to allow
# the app in System Settings > Privacy & Security the first time they open it.
set -euo pipefail

REPO="${0:A:h:h:h}"
OUT="$REPO/build/release"
FEED_BASE="https:/\$()/raw.githubusercontent.com/len3158/selfcontrol/master"

VERSION="$(xcodebuild -project "$REPO/SelfControl.xcodeproj" -target SelfControl -configuration Release \
  -showBuildSettings 2>/dev/null | awk '/ MARKETING_VERSION =/ {print $3; exit}')"

build_flavor() {   # $1 = name, $2 = arch, $3 = appcast file
  local name="$1" arch="$2" appcast="$3"
  local derived="$REPO/build/release-$name"
  print -P "%F{blue}----%f building $name ($arch)"
  rm -rf "$derived"
  xcodebuild -project "$REPO/SelfControl.xcodeproj" -scheme SelfControl -configuration Release \
    -derivedDataPath "$derived" ARCHS="$arch" ONLY_ACTIVE_ARCH=NO \
    SC_APPCAST_URL="$FEED_BASE/$appcast" build -quiet 2>&1 | grep -E "error:" || true

  local app="$derived/Build/Products/Release/SelfControl.app"
  [[ -d "$app" ]] || { print -P "%F{red}FAIL%f $name: no app built"; exit 1; }

  # every executable in the bundle must be exactly the requested architecture
  local bad=0
  while IFS= read -r bin; do
    local archs="$(lipo -archs "$bin" 2>/dev/null || true)"
    [[ -z "$archs" ]] && continue
    # prebuilt vendor frameworks (Sparkle) are universal; that's fine as long as they include $arch
    if [[ " $archs " != *" $arch "* ]]; then print "  $bin: $archs"; bad=1; fi
  done < <(find "$app" -type f -perm -u+x)
  (( bad )) && { print -P "%F{red}FAIL%f $name: binaries without $arch"; exit 1; }
  codesign --verify --deep --strict "$app"

  mkdir -p "$OUT"
  local zip="$OUT/SelfControl-$VERSION-$name.zip"
  rm -f "$zip"
  ditto -c -k --keepParent "$app" "$zip"
  print -P "%F{green}PASS%f $zip ($(lipo -archs "$app/Contents/MacOS/SelfControl"), feed $appcast)"
}

build_flavor AppleSilicon arm64 appcast.xml
[[ "${1:-}" == "--arm64-only" ]] || build_flavor Intel x86_64 appcast-intel.xml
