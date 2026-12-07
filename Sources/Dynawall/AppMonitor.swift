// Dynawall · by Neoblizz7x
// App access for mods (permission "apps"): which apps are installed / running / in front, their icons and, with the
// macOS Accessibility permission, the unread badge the Dock shows on them (WhatsApp, Discord, Slack, Mail, Messages…).
//
// What this can and cannot do, honestly: macOS has no public API that lets one app read another app's messages.
// Dynawall therefore shows what the system itself shows about an app: its icon, name, running / active state and the
// Dock badge. Apps that also play media (Spotify, Music, browsers) additionally carry the track through `nowPlaying`
// (see prelude.js, which joins this list with dy.media). A deeper integration for one specific app is an
// `AppDetailProvider` (below): register it and its dictionary is merged into that app's entry.
//
// Cost: nothing runs while no running mod has the "apps" permission. With one, the list refreshes on launch / quit /
// activate notifications (no polling) and the badges are read every few seconds, never while the wallpaper is paused.

import AppKit
import Combine
import ApplicationServices

/// Another source of facts for one app. Return nil when you have nothing. Called on the main thread at every refresh,
/// so keep it cheap (read cached state). Example: a Discord RPC client could return ["voiceChannel": "General"].
protocol AppDetailProvider {
    var bundleIDs: [String] { get }
    func details(for bundleID: String) -> [String: Any]?
}

final class AppMonitor {
    static let shared = AppMonitor()

    /// Well-known apps that are listed even when they are not running (so a mod can show "WhatsApp: not running" with
    /// its real icon). Keep in sync with APP_ALIASES in sdk/runtime/prelude.js (sdk/tests/runtime.test.js checks it).
    static let catalog: [String] = [
        "net.whatsapp.WhatsApp",
        "com.hnc.Discord",
        "com.spotify.client",
        "ru.keepcoder.Telegram",
        "com.tinyspeck.slackmacgap",
        "org.whispersystems.signal-desktop",
        "com.apple.MobileSMS",
        "com.apple.mail",
        "com.apple.Music",
        "com.apple.Safari",
        "com.google.Chrome",
        "org.mozilla.firefox",
        "com.brave.Browser",
        "company.thebrowser.Browser",
        "com.microsoft.edgemac",
        "com.microsoft.teams2",
        "us.zoom.xos",
        "notion.id",
        "md.obsidian",
        "com.microsoft.VSCode",
        "com.apple.dt.Xcode",
        "com.apple.Terminal",
        "com.apple.finder",
        "com.apple.iCal",
        "com.apple.Notes",
        "com.apple.FaceTime",
        "com.valvesoftware.steam",
        "com.twitter.twitter-mac",
        "com.facebook.archon",
        "com.burbn.instagram",
        "jp.naver.line.mac",
        "com.tencent.xinWeChat"
    ]

    /// Extra details per app, merged into the entry under "details".
    static var detailProviders: [AppDetailProvider] = []

    /// Fires on the main thread whenever `payload` changed.
    let changed = PassthroughSubject<Void, Never>()
    private(set) var payload: [String: Any] = ["list": [[String: Any]](), "active": "", "badgeAccess": false]

    private var users = 0
    private var observers: [NSObjectProtocol] = []
    private var badgeTimer: Timer?
    private var badges: [String: String] = [:]
    private var names: [String: String] = [:]          // installed, not running: bundle id -> display name
    private var lastJSON = ""
    private let iconCache = NSCache<NSString, NSImage>()
    private let badgeQueue = DispatchQueue(label: "dynawall.apps.badges", qos: .utility)
    private var badgeBusy = false

    private init() {}

    // MARK: lifetime (one count per running mod that has the "apps" permission)

    func retain() {
        users += 1
        if users == 1 { start() }
    }

    func release() {
        users = max(0, users - 1)
        if users == 0 { stop() }
    }

    private func start() {
        names = [:]
        let ws = NSWorkspace.shared
        for id in AppMonitor.catalog {
            guard let url = ws.urlForApplication(withBundleIdentifier: id) else { continue }
            var n = FileManager.default.displayName(atPath: url.path)
            if n.hasSuffix(".app") { n = String(n.dropLast(4)) }
            names[id] = n
        }
        let center = ws.notificationCenter
        let list: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification
        ]
        for n in list {
            observers.append(center.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        }
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.pollBadges() }
        t.tolerance = 1.5
        RunLoop.main.add(t, forMode: .common)
        badgeTimer = t
        refresh()
        pollBadges()
    }

    private func stop() {
        let center = NSWorkspace.shared.notificationCenter
        for o in observers { center.removeObserver(o) }
        observers = []
        badgeTimer?.invalidate()
        badgeTimer = nil
        badges = [:]
    }

    // MARK: building the list (main thread)

    private func entry(_ id: String, name: String, running: Bool, active: Bool, hidden: Bool) -> [String: Any] {
        var e: [String: Any] = ["id": id, "name": name, "installed": true, "running": running, "active": active, "hidden": hidden]
        if let b = badges[id] ?? badges["title:" + name] { e["badge"] = b }
        for p in AppMonitor.detailProviders where p.bundleIDs.contains(id) {
            if let d = p.details(for: id), JSONSerialization.isValidJSONObject(d) { e["details"] = d }
        }
        return e
    }

    func refresh() {
        guard users > 0 else { return }
        let ws = NSWorkspace.shared
        let front = ws.frontmostApplication?.bundleIdentifier ?? ""
        var seen = Set<String>()
        var list: [[String: Any]] = []
        for app in ws.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, !seen.contains(id) else { continue }
            seen.insert(id)
            list.append(entry(id, name: app.localizedName ?? id, running: true, active: id == front, hidden: app.isHidden))
            if list.count >= 80 { break }
        }
        for (id, name) in names.sorted(by: { $0.key < $1.key }) where !seen.contains(id) {
            list.append(entry(id, name: name, running: false, active: false, hidden: false))
        }
        let next: [String: Any] = ["list": list, "active": front, "badgeAccess": AXIsProcessTrusted()]
        guard JSONSerialization.isValidJSONObject(next),
              let d = try? JSONSerialization.data(withJSONObject: next, options: [.sortedKeys]),
              let json = String(data: d, encoding: .utf8), json != lastJSON else { return }
        lastJSON = json
        payload = next
        changed.send()
    }

    // MARK: icons

    /// The app's icon by bundle id (also for apps that are not running). nil when the app is not installed.
    func icon(for bundleID: String) -> NSImage? {
        let key = bundleID as NSString
        if let hit = iconCache.object(forKey: key) { return hit }
        let ws = NSWorkspace.shared
        guard !bundleID.isEmpty, let url = ws.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let img = ws.icon(forFile: url.path)
        img.size = NSSize(width: 128, height: 128)
        iconCache.setObject(img, forKey: key)
        return img
    }

    // MARK: Dock badges (Accessibility)

    var badgeAccessGranted: Bool { AXIsProcessTrusted() }

    /// Asks macOS to show its "allow Dynawall to control this computer" prompt. Only ever called from a button.
    func requestBadgeAccess() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    private func pollBadges() {
        guard users > 0, !SystemMonitor.shared.paused, !badgeBusy else { return }
        guard AXIsProcessTrusted() else {
            if !badges.isEmpty { badges = [:] }
            refresh()
            return
        }
        badgeBusy = true
        badgeQueue.async { [weak self] in
            let found = AppMonitor.readDockBadges()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.badgeBusy = false
                guard self.users > 0 else { return }
                self.badges = found
                self.refresh()
            }
        }
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success,
              let arr = v as? [AXUIElement] else { return [] }
        return arr
    }

    private static func string(_ e: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }

    private static func url(_ e: AXUIElement, _ attr: String) -> URL? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success else { return nil }
        return v as? URL
    }

    /// Reads the little red number the Dock draws on an app's icon (the item's "AXStatusLabel"). Runs off the main thread.
    private static func readDockBadges() -> [String: String] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        var out: [String: String] = [:]
        for list in children(root) {
            for item in children(list) {
                guard let label = string(item, "AXStatusLabel"), !label.isEmpty else { continue }
                if let u = url(item, "AXURL"), let id = Bundle(url: u)?.bundleIdentifier {
                    out[id] = label
                } else if let title = string(item, kAXTitleAttribute as String) {
                    out["title:" + title] = label
                }
            }
        }
        return out
    }

    // MARK: control (permission "apps.control" is checked by the caller)

    func perform(_ command: String, bundleID: String) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        switch command {
        case "open":
            if let app = running {
                app.unhide()
                app.activate(options: [.activateAllWindows])
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            }
        case "hide":
            running?.hide()
        default:
            break
        }
    }
}
