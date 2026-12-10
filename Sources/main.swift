// BatteryGuard: when the battery hits the threshold (default 2%) while unplugged,
// hide every other app (kicking games like League out of full screen), cover every
// screen with a warning and loop an alarm until you plug in. It never changes
// your volume.
//
// Runs as a background agent (no Dock icon). launchd starts it at login and
// restarts it if it ever exits; see install.sh.

import AppKit
import AVFoundation
import IOKit.ps

// MARK: - Settings

let defaults = UserDefaults.standard  // domain = bundle id, local.batteryguard
/// Alert at or below this percentage. Change with:
///   defaults write local.batteryguard threshold -int 3
var threshold: Int {
    let v = defaults.integer(forKey: "threshold")
    return v > 0 ? v : 2
}
let soundPath = "/System/Library/Sounds/Sosumi.aiff"
let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/BatteryGuard.log")

func log(_ msg: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(msg)\n"
    FileHandle.standardError.write(line.data(using: .utf8)!)
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.data(using: .utf8)!.write(to: logURL)
    }
}

// MARK: - Battery

struct BatteryState {
    var percent: Int
    var onAC: Bool
    var hasBattery: Bool
}

func readBattery() -> BatteryState {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return BatteryState(percent: 100, onAC: true, hasBattery: false) }

    for src in list {
        guard let d = IOPSGetPowerSourceDescription(info, src)?.takeUnretainedValue() as? [String: Any],
              (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
        else { continue }
        let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 100
        let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
        let pct = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
        let onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        return BatteryState(percent: pct, onAC: onAC, hasBattery: true)
    }
    return BatteryState(percent: 100, onAC: true, hasBattery: false)
}

// MARK: - Alert

final class AlertController {
    private var windows: [NSWindow] = []
    private var player: AVAudioPlayer?
    private var rehideTimer: Timer?
    private var label: NSTextField?
    private(set) var isShowing = false

    func show(percent: Int, test: Bool) {
        if isShowing { update(percent: percent); return }
        isShowing = true
        log("ALERT at \(percent)%\(test ? " (test)" : "")")

        // 1. Get everything else off the screen. Hiding the full-screen app
        //    drops you out of its Space; this needs no Accessibility permission.
        NSApp.activate(ignoringOtherApps: true)
        hideOthers()

        // 2. Cover every screen, above full-screen apps and on every Space.
        for screen in NSScreen.screens { windows.append(makeWindow(on: screen, percent: percent)) }
        windows.first?.makeKeyAndOrderFront(nil)

        // 3. Looping alarm, at whatever system volume you already have.
        if let p = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: soundPath)) {
            p.numberOfLoops = -1
            p.volume = 1
            p.play()
            player = p
        } else {
            NSSound.beep()
        }

        // Games sometimes grab the screen back; keep pushing them away.
        rehideTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.isShowing else { return }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() {
                NSApp.activate(ignoringOtherApps: true)
                self.hideOthers()
                self.windows.forEach { $0.orderFrontRegardless() }
            }
        }
    }

    func update(percent: Int) {
        label?.stringValue = "\(percent)%"
    }

    func dismiss(reason: String) {
        guard isShowing else { return }
        isShowing = false
        log("Alert dismissed: \(reason)")
        rehideTimer?.invalidate(); rehideTimer = nil
        player?.stop(); player = nil
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        label = nil
    }

    private func hideOthers() {
        NSApp.hideOtherApplications(nil)
        // Belt and braces: hide any regular app that is still visible.
        for app in NSWorkspace.shared.runningApplications
        where app.processIdentifier != getpid() && app.activationPolicy == .regular && !app.isHidden {
            app.hide()
        }
    }

    private func makeWindow(on screen: NSScreen, percent: Int) -> NSWindow {
        let w = KeyableWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        // Above the shield window a game draws when it captures the display.
        w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isOpaque = false
        w.backgroundColor = NSColor(calibratedRed: 0.75, green: 0, blue: 0, alpha: 0.94)
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false

        let title = NSTextField(labelWithString: "BATTERY CRITICAL")
        title.font = .systemFont(ofSize: 96, weight: .black)
        let pct = NSTextField(labelWithString: "\(percent)%")
        pct.font = .monospacedDigitSystemFont(ofSize: 220, weight: .heavy)
        if label == nil { label = pct }
        let sub = NSTextField(labelWithString: "Plug in your charger now. Your Mac is about to shut down.")
        sub.font = .systemFont(ofSize: 36, weight: .semibold)
        for t in [title, pct, sub] { t.textColor = .white; t.alignment = .center }

        let button = NSButton(title: "Dismiss (stops the alarm until plugged in)", target: self, action: #selector(dismissClicked))
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.font = .systemFont(ofSize: 20, weight: .medium)

        let stack = NSStackView(views: [title, pct, sub, button])
        stack.orientation = .vertical
        stack.spacing = 28
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView(frame: screen.frame)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        w.contentView = content
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        return w
    }

    @objc private func dismissClicked() { onUserDismiss?() }
    var onUserDismiss: (() -> Void)?
}

final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Monitor

final class Monitor: NSObject, NSApplicationDelegate {
    let alert = AlertController()
    var timer: Timer?
    /// Set when the user dismisses; cleared when plugged in or charge rises above threshold.
    var snoozed = false
    var lastLoggedPercent = -1
    var activity: NSObjectProtocol?
    let testMode = CommandLine.arguments.contains("--test")

    func applicationDidFinishLaunching(_ note: Notification) {
        // Never let macOS nap, throttle or auto-terminate us.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled, .automaticTerminationDisabled],
            reason: "Watching for critical battery")
        ProcessInfo.processInfo.disableAutomaticTermination("battery watch")
        ProcessInfo.processInfo.disableSuddenTermination()

        alert.onUserDismiss = { [weak self] in
            self?.snoozed = true
            self?.alert.dismiss(reason: "user")
        }

        let b = readBattery()
        log("BatteryGuard started (pid \(getpid()), threshold \(threshold)%, battery \(b.percent)%, \(b.onAC ? "AC" : "battery"))")

        if testMode {
            alert.show(percent: b.percent, test: true)
            Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in
                self.alert.dismiss(reason: "test finished"); NSApp.terminate(nil)
            }
            return
        }

        // Instant updates from IOKit, plus a poll as a fallback.
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<Monitor>.fromOpaque(ctx).takeUnretainedValue().check()
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.check() }
        timer?.tolerance = 2
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        check()
    }

    @objc func didWake() { check() }

    func check() {
        let b = readBattery()
        guard b.hasBattery else { return }
        if b.percent != lastLoggedPercent && b.percent <= threshold + 3 {
            log("battery \(b.percent)% \(b.onAC ? "AC" : "battery")")
        }
        lastLoggedPercent = b.percent

        if b.onAC || b.percent > threshold {
            snoozed = false
            alert.dismiss(reason: b.onAC ? "plugged in" : "charge above threshold")
            return
        }
        if snoozed { return }
        alert.show(percent: b.percent, test: false)
    }

    // Closing windows never quits us. If we're killed anyway, launchd restarts us.
    // (We don't refuse termination: that would block logout and shutdown.)
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let monitor = Monitor()
app.delegate = monitor
signal(SIGPIPE, SIG_IGN)
app.run()
