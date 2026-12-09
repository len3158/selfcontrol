#!/bin/sh
# Generates the helper daemon's launchd plist for SMAppService.
# Its label/Mach service come from SC_BUNDLE_PREFIX (Config/Base.xcconfig), so the
# fork never collides with the official SelfControl (org.eyebeam.*). See Common/SCIdentity.h.
set -eu
: "${SC_BUNDLE_PREFIX:?SC_BUNDLE_PREFIX must be set (Config/Base.xcconfig)}"

LABEL="${SC_BUNDLE_PREFIX}.daemon"
OUT_DIR="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Library/LaunchDaemons"
OUT="${OUT_DIR}/${LABEL}.plist"
mkdir -p "${OUT_DIR}"

cat > "${OUT}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>${LABEL}</string>
	<!-- path relative to the app bundle; SMAppService runs the daemon in place -->
	<key>BundleProgram</key>
	<string>Contents/Library/LaunchServices/selfcontrold</string>
	<!-- shows the app (not a bare executable) in System Settings > Login Items -->
	<key>AssociatedBundleIdentifiers</key>
	<array>
		<string>${SC_BUNDLE_PREFIX}</string>
	</array>
	<key>MachServices</key>
	<dict>
		<key>${LABEL}</key>
		<true/>
	</dict>
	<!-- start at boot so an active block is re-applied after a restart -->
	<key>RunAtLoad</key>
	<true/>
	<!-- restart after a crash, but let the daemon exit cleanly when no block is running -->
	<key>KeepAlive</key>
	<dict>
		<key>SuccessfulExit</key>
		<false/>
	</dict>
	<key>Nice</key>
	<integer>5</integer>
</dict>
</plist>
PLIST
plutil -lint "${OUT}" >/dev/null
