// Dynawall · by Neoblizz7x
import AppKit
import Combine
import CoreGraphics
import ServiceManagement

enum FeatureState: Equatable {
    case on
    case off
    case needsPermission(String)     // switched on, but macOS has not allowed it yet
    case standby(String)             // nothing to do right now (e.g. the player isn't open yet)
    case unavailable(String)         // can't be used on this Mac

    /// Things that still need the user are what the setup window keeps asking about.
    var isDone: Bool {
        switch self {
        case .off, .needsPermission: return false
        default: return true
        }
    }
}

struct SetupFeature: Identifiable, Equatable {
    let id: String
    let system: Bool
    let icon: String
    let title: String
    let detail: String
    var state: FeatureState = .off
}

/// Start with the Mac at login. Uses the system login-item service (macOS 13+), and a LaunchAgent on older systems.
enum LoginItem {
    private static var plist: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/com.neoblizz7x.Dynawall.plist")
    }

    static var state: FeatureState {
        if #available(macOS 13.0, *) {
            switch SMAppService.mainApp.status {
            case .enabled: return .on
            case .requiresApproval: return .needsPermission("Approve Dynawall in System Settings > General > Login Items")
            default: break
            }
        }
        return FileManager.default.fileExists(atPath: plist.path) ? .on : .off
    }

    static func enable() {
        if #available(macOS 13.0, *) {
            do { try SMAppService.mainApp.register(); return } catch { /* fall back to a LaunchAgent */ }
        }
        guard let exe = Bundle.main.executablePath else { return }
        let dict: [String: Any] = ["Label": "com.neoblizz7x.Dynawall", "ProgramArguments": [exe], "RunAtLoad": true]
        try? FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = (dict as NSDictionary).write(to: plist, atomically: true)
    }
}

/// Knows which features are switched on, asks macOS for the permissions they need, and tells the setup window what is still open.
final class SetupManager: ObservableObject {
    static let shared = SetupManager()

    @Published private(set) var features: [SetupFeature]
    @Published private(set) var busy = false

    var pending: Int { features.filter { !$0.state.isDone }.count }

    private let store = SettingsStore.shared
    private let queue = DispatchQueue(label: "dynawall.setup", qos: .userInitiated)

    /// Apps Dynawall talks to with Apple Events (Settings > Media).
    private static let targets: [(name: String, bundle: String)] = [
        ("Apple Music", "com.apple.Music"), ("Spotify", "com.spotify.client"),
        ("Google Chrome", "com.google.Chrome"), ("Brave", "com.brave.Browser"),
        ("Microsoft Edge", "com.microsoft.edgemac"), ("Arc", "company.thebrowser.Browser"),
        ("Vivaldi", "com.vivaldi.Vivaldi"), ("Opera", "com.operasoftware.Opera"),
        ("Chromium", "org.chromium.Chromium"), ("Safari", "com.apple.Safari")
    ]

    private init() {
        features = [
            SetupFeature(id: "login", system: true, icon: "power", title: "Start at login",
                         detail: "Open Dynawall automatically so the wallpaper is always there."),
            SetupFeature(id: "automation", system: true, icon: "applescript", title: "Control Music, Spotify and browsers",
                         detail: "Lets the player card and lyrics read what is playing, and lets mods play, pause and skip."),
            SetupFeature(id: "audio", system: true, icon: "waveform", title: "Audio-reactive wallpapers",
                         detail: "Listens to system audio so mods can react to music. Needs “Screen & System Audio Recording”. Nothing is recorded."),
            SetupFeature(id: "nowplaying", system: false, icon: "music.note", title: "Now playing",
                         detail: "Apple Music, Spotify and YouTube / YouTube Music with cover art and a timeline."),
            SetupFeature(id: "lyrics", system: false, icon: "text.quote", title: "Lyrics",
                         detail: "Finds line-by-line lyrics for the playing song (title and artist are sent to lrclib.net)."),
            SetupFeature(id: "tint", system: false, icon: "menubar.rectangle", title: "Menu bar tint",
                         detail: "Keeps the menu bar colour in step with the wallpaper."),
            SetupFeature(id: "smartpause", system: false, icon: "bolt.badge.clock", title: "Smart pause",
                         detail: "Pauses the video when windows cover it and in Low Power Mode, to save battery and CPU.")
        ]
        // coming back from System Settings: pick up whatever the user just allowed
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    // MARK: state

    /// Re-reads every feature. `done` gets the number of features that are still not enabled.
    func refresh(_ done: ((Int) -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let automation = self.automationState(ask: false)
            DispatchQueue.main.async {
                var f = self.features
                for i in f.indices {
                    switch f[i].id {
                    case "login": f[i].state = LoginItem.state
                    case "automation": f[i].state = automation
                    case "audio": f[i].state = self.audioState()
                    case "nowplaying":
                        let all = Set(NowPlayingMonitor.shared.providers.map { $0.id })
                        f[i].state = NowPlayingMonitor.shared.enabled.isSuperset(of: all) ? .on : .off
                    case "lyrics": f[i].state = LyricsMonitor.shared.enabled ? .on : .off
                    case "tint": f[i].state = self.store.perf.tintSyncSeconds > 0 ? .on : .off
                    case "smartpause": f[i].state = (self.store.perf.pauseWhenCovered && self.store.perf.pauseInLowPower) ? .on : .off
                    default: break
                    }
                }
                if f != self.features { self.features = f }
                done?(self.pending)
            }
        }
    }

    /// 0 = allowed, -1743 = refused, -1744 = not asked yet, -600 = the app isn't running.
    private static func permission(_ bundle: String, ask: Bool) -> OSStatus {
        let d = NSAppleEventDescriptor(bundleIdentifier: bundle)
        guard let p = d.aeDesc else { return -600 }
        let wildcard = OSType(0x2A2A2A2A)           // '****'
        return AEDeterminePermissionToAutomateTarget(p, wildcard, wildcard, ask)
    }

    /// Runs on the setup queue: asking can block until the user answers macOS's prompt.
    private func automationState(ask: Bool) -> FeatureState {
        let ws = NSWorkspace.shared
        let installed = Self.targets.filter { ws.urlForApplication(withBundleIdentifier: $0.bundle) != nil }
        if installed.isEmpty { return .unavailable("No supported player or browser found on this Mac") }
        let running = installed.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundle).isEmpty }
        // macOS can only ask about an app that is open; it asks by itself the first time Dynawall talks to it
        if running.isEmpty { return .standby("macOS will ask when you open Music, Spotify or a browser") }
        var missing: [String] = []
        for t in running where Self.permission(t.bundle, ask: ask) != 0 { missing.append(t.name) }
        if missing.isEmpty { return .on }
        return .needsPermission("Allow Dynawall to control " + missing.joined(separator: ", ") + " in Privacy & Security > Automation")
    }

    private func audioState() -> FeatureState {
        guard #available(macOS 13.0, *) else {
            return .unavailable("System audio capture needs macOS 13. You can still use an input device in Settings > Audio.")
        }
        switch store.audioMode {
        case "off": return .off
        case "input": return .on
        default:
            return CGPreflightScreenCaptureAccess() ? .on : .needsPermission("Allow “Screen & System Audio Recording” for Dynawall, then reopen it")
        }
    }

    // MARK: enabling

    func enable(_ id: String, then next: (() -> Void)? = nil) {
        switch id {
        case "login":
            LoginItem.enable()
            if case .needsPermission = LoginItem.state { open("x-apple.systempreferences:com.apple.LoginItems-Settings.extension") }
            finish(next)
        case "automation":
            queue.async { [weak self] in
                guard let self = self else { return }
                let s = self.automationState(ask: true)
                DispatchQueue.main.async {
                    if case .needsPermission = s { self.open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") }
                    self.finish(next)
                }
            }
        case "audio":
            if #available(macOS 13.0, *) {
                if store.audioMode == "off" { store.audioMode = "system" }
                if store.audioMode != "input", !CGPreflightScreenCaptureAccess() {
                    let key = "setup.askedScreenCapture"
                    if UserDefaults.standard.bool(forKey: key) {
                        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")   // macOS only asks once
                    } else {
                        UserDefaults.standard.set(true, forKey: key)
                        _ = CGRequestScreenCaptureAccess()
                    }
                }
            }
            finish(next)
        case "nowplaying":
            NowPlayingMonitor.shared.enabled = Set(NowPlayingMonitor.shared.providers.map { $0.id })
            finish(next)
        case "lyrics":
            LyricsMonitor.shared.enabled = true
            finish(next)
        case "tint":
            if store.perf.tintSyncSeconds <= 0 { store.perf.tintSyncSeconds = 5 }
            finish(next)
        case "smartpause":
            store.perf.pauseWhenCovered = true
            store.perf.pauseInLowPower = true
            finish(next)
        default:
            finish(next)
        }
    }

    /// Turns on everything that is still off. The two macOS prompts run one after the other, never together.
    func enableAll() {
        guard !busy else { return }
        busy = true
        let open = Set(features.filter { !$0.state.isDone }.map { $0.id })
        for id in ["login", "nowplaying", "lyrics", "tint", "smartpause"] where open.contains(id) { enable(id) }
        func askAudio() {
            if open.contains("audio") { enable("audio") { self.endBusy() } } else { endBusy() }
        }
        if open.contains("automation") { enable("automation") { askAudio() } } else { askAudio() }
    }

    private func endBusy() {
        busy = false
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() }
    }

    private func finish(_ next: (() -> Void)?) {
        if let n = next { n() } else { refresh() }
    }

    private func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }
}
