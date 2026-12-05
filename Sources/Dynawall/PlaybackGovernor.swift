// Dynawall · by Neoblizz7x
import AppKit
import IOKit.ps

/// Watches the things that make playing the wallpaper pointless (screens asleep, locked, screen saver,
/// on battery, Low Power Mode) and tells the controller to re-evaluate. Costs nothing while idle: it only reacts to events.
final class PlaybackGovernor {
    private let onChange: () -> Void
    private(set) var screensAsleep = false
    private(set) var sessionInactive = false
    private(set) var screensaver = false
    private(set) var onBattery = false
    private(set) var lowPower = false
    private var powerSource: CFRunLoopSource?

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        let ws = NSWorkspace.shared.notificationCenter
        let main = OperationQueue.main
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: main) { [weak self] _ in self?.set { $0.screensAsleep = true } }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: main) { [weak self] _ in self?.set { $0.screensAsleep = false } }
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: main) { [weak self] _ in self?.set { $0.sessionInactive = true } }
        ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: main) { [weak self] _ in self?.set { $0.sessionInactive = false } }

        let dn = DistributedNotificationCenter.default()
        dn.addObserver(forName: NSNotification.Name("com.apple.screensaver.didstart"), object: nil, queue: main) { [weak self] _ in self?.set { $0.screensaver = true } }
        dn.addObserver(forName: NSNotification.Name("com.apple.screensaver.didstop"), object: nil, queue: main) { [weak self] _ in self?.set { $0.screensaver = false } }
        dn.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: main) { [weak self] _ in self?.set { $0.sessionInactive = true } }
        dn.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: main) { [weak self] _ in self?.set { $0.sessionInactive = false } }

        if #available(macOS 12.0, *) {
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: main) { [weak self] _ in
                self?.set { $0.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
            }
        }

        onBattery = Self.readOnBattery()
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ptr in
            guard let ptr = ptr else { return }
            let me = Unmanaged<PlaybackGovernor>.fromOpaque(ptr).takeUnretainedValue()
            DispatchQueue.main.async { me.set { $0.onBattery = PlaybackGovernor.readOnBattery() } }
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            powerSource = src
        }
    }

    deinit {
        if let s = powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .defaultMode) }
    }

    private func set(_ f: (PlaybackGovernor) -> Void) {
        f(self)
        onChange()
    }

    private static func readOnBattery() -> Bool {
        guard let snap = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snap)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPSBatteryPowerValue
    }

    /// True when nothing on any screen needs to move.
    func shouldPauseAll(_ perf: PerfSettings) -> Bool {
        if screensAsleep || sessionInactive || screensaver { return true }
        if perf.pauseOnBattery && onBattery { return true }
        if perf.pauseInLowPower && lowPower { return true }
        return false
    }
}
