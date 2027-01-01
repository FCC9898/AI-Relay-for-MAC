#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="AI Relay Wake.app"
mkdir -p "$app/Contents/MacOS"
swiftc -D WAKE_HELPER -O -whole-module-optimization -module-cache-path /tmp/relay-swift-cache History.swift Wake.swift WakeHelper.swift -o "$app/Contents/MacOS/RelayWake"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.fcc.AIRelay.Wake</string>
<key>CFBundleExecutable</key><string>RelayWake</string>
<key>CFBundleName</key><string>AI Relay Wake</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.0</string>
<key>CFBundleVersion</key><string>6</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign "${RELAY_SIGN_IDENTITY:--}" "$app"
