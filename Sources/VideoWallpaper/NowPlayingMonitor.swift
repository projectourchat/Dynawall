import AppKit
import Combine

struct MediaInfo: Codable, Equatable {
    var source: String      // "Music" or "Spotify"
    var title: String
    var artist: String
    var position: Double    // seconds
    var duration: Double    // seconds
    var playing: Bool
}

/// Reads the current track from Apple Music and Spotify (only if they are already running).
/// The first query makes macOS ask for Automation permission.
final class NowPlayingMonitor: ObservableObject {
    static let shared = NowPlayingMonitor()
    @Published var media: MediaInfo? = nil
    private let queue = DispatchQueue(label: "videowallpaper.nowplaying")
    private var inFlight = false

    private init() {
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.poll() }
        poll()
    }

    private func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func poll() {
        guard !inFlight else { return }
        var apps: [String] = []
        if isRunning("com.apple.Music") { apps.append("Music") }
        if isRunning("com.spotify.client") { apps.append("Spotify") }
        if apps.isEmpty {
            if media != nil { media = nil }
            return
        }
        inFlight = true
        queue.async { [weak self] in
            var found: [MediaInfo] = []
            for app in apps {
                if let m = NowPlayingMonitor.query(app) { found.append(m) }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.inFlight = false
                let pick = found.first(where: { $0.playing }) ?? found.first
                if self.media != pick { self.media = pick }
            }
        }
    }

    private static func query(_ app: String) -> MediaInfo? {
        let script = """
        tell application "\(app)"
            if player state is stopped then return "stopped"
            set st to (player state as string)
            set t to current track
            return st & "|||" & (name of t) & "|||" & (artist of t) & "|||" & ((player position) as integer) & "|||" & ((duration of t) as integer)
        end tell
        """
        guard let out = runOSA(script) else { return nil }
        let p = out.components(separatedBy: "|||")
        guard p.count == 5, let pos = Double(p[3]), var dur = Double(p[4]) else { return nil }
        if dur > 10000 { dur /= 1000 }   // Spotify reports milliseconds
        return MediaInfo(source: app, title: p[1], artist: p[2],
                         position: pos, duration: dur, playing: p[0] == "playing")
    }

    private static func runOSA(_ source: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
