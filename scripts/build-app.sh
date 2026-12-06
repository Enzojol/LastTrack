#!/bin/bash
# Builds build/AgentWake.app from a release build: the menu-bar app plus the agentwake CLI,
# ad hoc signed. Does not launch anything.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="0.1.0"
if ! grep -q "current = \"$VERSION\"" Sources/AgentWakeCore/Basics.swift; then
    echo "VERSION $VERSION differs from AgentWakeVersion.current" >&2
    exit 1
fi
APP="$ROOT/build/AgentWake.app"

swift build -c release --product AgentWakeApp
swift build -c release --product agentwake
BIN="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/AgentWakeApp" "$APP/Contents/MacOS/AgentWakeApp"
cp "$BIN/agentwake" "$APP/Contents/MacOS/agentwake"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.agentwake.app</string>
    <key>CFBundleName</key>
    <string>AgentWake</string>
    <key>CFBundleDisplayName</key>
    <string>AgentWake</string>
    <key>CFBundleExecutable</key>
    <string>AgentWakeApp</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>fr</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

codesign --force --sign - "$APP/Contents/MacOS/agentwake"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

echo "built $APP"
