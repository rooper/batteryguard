#!/bin/bash
# Stop BatteryGuard and remove it. This is the only way it stays stopped.
LABEL="local.batteryguard"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/BatteryGuard.app"
echo "BatteryGuard removed."
