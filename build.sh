#!/bin/bash
# Tests, then builds WheelGlide.app next to this script.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 Motion.swift tests/main.swift -o "$tmp/tests"
"$tmp/tests"
app=WheelGlide.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.wheelglide</string>
<key>CFBundleName</key><string>WheelGlide</string>
<key>CFBundleExecutable</key><string>WheelGlide</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>LSMultipleInstancesProhibited</key><true/>
</dict></plist>
P
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Motion.swift main.swift -o "$app/Contents/MacOS/WheelGlide"
# Hardened runtime: blocks library injection and debugger attachment.
codesign --force --options runtime --sign - "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"
