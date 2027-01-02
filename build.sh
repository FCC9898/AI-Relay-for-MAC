#!/bin/bash
set -eu
cd "$(dirname "$0")"
if ! test -f "AI Relay Wake.app/Contents/MacOS/RelayWake"; then bash BuildWake.sh; fi
codesign --verify --strict "AI Relay Wake.app"
app="AI Relay.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -whole-module-optimization -module-cache-path /tmp/relay-swift-cache Engine.swift Quota.swift History.swift Language.swift Appearance.swift Picker.swift Wake.swift WakeHelper.swift App.swift -o "$app/Contents/MacOS/AIRelay"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.fcc.AIRelay</string>
<key>CFBundleExecutable</key><string>AIRelay</string>
<key>CFBundleName</key><string>AI Relay</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.14.0</string>
<key>CFBundleVersion</key><string>24</string>
<key>CFBundleIconFile</key><string>Relay</string>
</dict></plist>
PLIST
if test -f Relay.icns; then cp Relay.icns "$app/Contents/Resources/"; fi
codesign --force --sign "${RELAY_SIGN_IDENTITY:--}" "$app"
