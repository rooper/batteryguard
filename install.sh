#!/bin/bash
# Build BatteryGuard, install it to ~/Applications, and register a LaunchAgent
# that starts it at login and restarts it whenever it exits.
set -euo pipefail
cd "$(dirname "$0")"

APP="$HOME/Applications/BatteryGuard.app"
LABEL="local.batteryguard"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

echo "Building..."
BUILD="$(mktemp -d)"
swiftc -O -o "$BUILD/BatteryGuard" Sources/main.swift \
    -framework AppKit -framework AVFoundation -framework IOKit

echo "Installing $APP"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
mkdir -p "$APP/Contents/MacOS" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cp Info.plist "$APP/Contents/Info.plist"
cp "$BUILD/BatteryGuard" "$APP/Contents/MacOS/BatteryGuard"
codesign --force --sign - "$APP"
rm -rf "$BUILD"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$APP/Contents/MacOS/BatteryGuard</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ThrottleInterval</key><integer>5</integer>
    <key>ProcessType</key><string>Interactive</string>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>StandardErrorPath</key><string>$HOME/Library/Logs/BatteryGuard.stderr.log</string>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$(id -u)" "$PLIST"
launchctl enable "gui/$(id -u)/$LABEL"
sleep 1
launchctl print "gui/$(id -u)/$LABEL" | grep -E "state =|pid =" || true
echo "Installed. Log: ~/Library/Logs/BatteryGuard.log"
echo "Test the alert (15 s): $APP/Contents/MacOS/BatteryGuard --test"
