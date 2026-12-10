# BatteryGuard

When the battery reaches 2% and the Mac is unplugged, BatteryGuard:

1. hides every other app, which drops League or any other full-screen app out of full screen
2. covers every screen with a red warning that sits above full-screen apps and shows on every Space
3. loops an alarm at your current volume (it never changes your volume)

It hides the apps again every 2 s if a game takes the screen back. The alert closes when you plug in. **Dismiss** silences it until you next plug in.

## Requirements

A Mac laptop on macOS 13 or later, with the Xcode Command Line Tools installed (`xcode-select --install`).

## Install / uninstall

```sh
./install.sh     # builds, installs ~/Applications/BatteryGuard.app, starts it
./uninstall.sh   # the only way to stop it for good
```

A LaunchAgent (`~/Library/LaunchAgents/local.batteryguard.plist`) starts it at login with `KeepAlive`. If it crashes, is killed or is force-quit, launchd restarts it within about 5 s.

## Test

```sh
~/Applications/BatteryGuard.app/Contents/MacOS/BatteryGuard --test   # real alert for 15 s
```

## Settings

```sh
defaults write local.batteryguard threshold -int 3   # alert at 3% instead of 2%
launchctl kickstart -k gui/$(id -u)/local.batteryguard
```

Log: `~/Library/Logs/BatteryGuard.log`
