// Dynawall · by Neoblizz7x
import AppKit
import Combine

// MARK: - Public data model (this is what mods see as `vw.media`)

struct MediaInfo: Codable, Equatable {
    var source: String          // "Music", "Spotify", "YouTube", "YouTube Music"
    var app: String             // "Music", "Spotify", "Google Chrome", "Safari", ...
    var kind: String            // "audio" or "video"
    var title: String
    var artist: String          // channel name for YouTube
    var album: String
    var position: Double        // seconds
    var duration: Double        // seconds, 0 when unknown / live
    var playing: Bool
    var trackID: String         // stable id of the track / video, changes when the track changes
    var url: String             // page or track URL, "" if none
    var canControl: Bool        // play / pause / next / previous work
    var canSeek: Bool
    var isAd: Bool
    /// true when the browser does not allow scripting: play state comes from the sound the browser makes and the
    /// position is counted by Dynawall (it can drift after a seek). Lyrics still follow it; Timing can correct it.
    var estimated: Bool = false
    /// Playback speed (YouTube can run at 0.25x...2x). Position is in media time, so mods extrapolate with it.
    var rate: Double = 1
    /// True for a live stream (no duration, no end).
    var live: Bool = false
    /// Epoch milliseconds at which `position` was true (when the player was actually asked, not when the answer arrived).
    var at: Double = 0
    /// Goes up every time the same song starts over (repeat, replay), so the timeline and lyrics restart from 0.
    var session: Int = 0
}

/// Cover art or video thumbnail, already downloaded and downscaled by the app, so mods need no network access.
struct MediaArtwork: Codable, Equatable {
    var id: String             // matches MediaInfo.trackID
    var url: String            // data:image/jpeg;base64,...
    var color: String          // dominant colour as #RRGGBB
    var aspect: Double         // width / height (1 for album art, ~1.78 for video thumbnails)
}

enum MediaCommand {
    case play, pause, toggle, next, previous
    case seek(Double)

    init?(name: String, arg: Double?) {
        switch name {
        case "play": self = .play
        case "pause": self = .pause
        case "toggle": self = .toggle
        case "next": self = .next
        case "previous": self = .previous
        case "seek":
            guard let a = arg, a.isFinite else { return nil }
            self = .seek(max(0, a))
        default: return nil
        }
    }
}

struct MediaCandidate {
    var info: MediaInfo
    var provider: String        // provider id
    var artHints: [String]      // image URLs to try, best first (empty for Apple Music, which is read from the app)
    var handle: String          // provider-private data used to find the player again for commands
    /// When `info.position` was true. Providers set it to the middle of the query, or to the browser's own clock.
    var sampledAt: Date = Date()
}

struct FetchResult {
    var candidates: [MediaCandidate] = []
    var note: String? = nil     // shown in Settings > Media
}

/// A source of "what is playing". To support another player, implement this and add it to `NowPlayingMonitor.providers`.
protocol MediaProvider: AnyObject {
    var id: String { get }
    var title: String { get }
    func isRunning() -> Bool
    func fetch() -> FetchResult                         // called off the main thread
    func artwork(_ c: MediaCandidate) -> NSImage?       // called off the main thread
    func perform(_ cmd: MediaCommand, on c: MediaCandidate) -> Bool
}

// MARK: - Monitor

/// Combines every enabled provider into one "now playing" state, fetches artwork, and relays transport commands.
final class NowPlayingMonitor: ObservableObject {
    static let shared = NowPlayingMonitor()

    @Published var media: MediaInfo? = nil
    @Published var artwork: MediaArtwork? = nil
    @Published var status: [String: String] = [:]
    @Published var enabled: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(enabled), forKey: "media.sources")
            poll(force: true)
        }
    }

    let providers: [MediaProvider] = [PlayerProvider.music, PlayerProvider.spotify, BrowserProvider()]

    private var current: MediaCandidate?
    private var lastKey = ""
    private var inFlight = false
    private var nextPollAt = Date.distantPast
    /// When `media.position` was last published. Mods and Settings extrapolate from it, so the position does not need
    /// to be re-published every second (each publish wakes every mod and every observing view).
    private(set) var positionStamp = Date()
    private var artLoading: String?
    private var artFailed: [String: Date] = [:]
    private var artCache: [String: MediaArtwork] = [:]
    private var artOrder: [String] = []
    private let artQueue = DispatchQueue(label: "dynawall.nowplaying.art")
    private let ctlQueue = DispatchQueue(label: "dynawall.nowplaying.control")

    private init() {
        let saved = UserDefaults.standard.array(forKey: "media.sources") as? [String]
        enabled = Set(saved ?? ["music", "spotify", "browser"])
        // ticks faster than the poll gap on purpose: a 1 s gap checked by a 1 s timer lands just short of the deadline and waits a whole extra tick
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .common)
        poll()
    }

    // MARK: Polling

    private var lastActivity: Bool? = nil
    private var lastSoundCheck = Date.distantPast
    private var pendingForce = false

    private func poll(force: Bool = false) {
        guard !inFlight else { if force { pendingForce = true }; return }
        // Cheap check (no osascript): when a browser starts or stops making sound, look at once instead of waiting.
        if Date().timeIntervalSince(lastSoundCheck) >= 1, enabled.contains("browser"),
           let b = providers.first(where: { $0.id == "browser" }) as? BrowserProvider, b.isRunning() {
            lastSoundCheck = Date()
            let now = b.isMakingSound()
            if now != lastActivity { lastActivity = now; nextPollAt = .distantPast }
        }
        if !force && Date() < nextPollAt { return }
        let active = providers.filter { enabled.contains($0.id) && $0.isRunning() }

        var st = status
        for p in providers {
            if !enabled.contains(p.id) { st[p.id] = "Off" }
            else if !active.contains(where: { $0.id == p.id }) { st[p.id] = "Not running" }
        }
        if st != status { status = st }

        if active.isEmpty { publish(nil, []); nextPollAt = Date().addingTimeInterval(5); return }

        inFlight = true
        let group = DispatchGroup()
        let lock = NSLock()
        var results: [String: FetchResult] = [:]
        for p in active {
            DispatchQueue.global(qos: .utility).async(group: group) {
                let r = p.fetch()
                lock.lock(); results[p.id] = r; lock.unlock()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.inFlight = false
            var all: [MediaCandidate] = []
            var st = self.status
            for p in active {
                guard let r = results[p.id] else { continue }
                all += r.candidates
                st[p.id] = r.candidates.isEmpty ? (r.note ?? "Nothing playing")
                                                : (r.note ?? "Playing: \(r.candidates[0].info.title)")
            }
            if st != self.status { self.status = st }
            self.publish(self.pick(from: all), all)
            // each poll runs osascript / browser scripting: ask less often while idle, paused or hidden
            let estimating = self.media?.estimated == true
            let fast = self.media?.playing == true && LyricsMonitor.shared.wantsFastClock
            // an ad is watched closely too, so the song (and its lyrics) come back the moment the ad ends
            let adWatch = self.media?.isAd == true
            let gap: TimeInterval = SystemMonitor.shared.paused ? 8
                : ((fast || adWatch) ? 1 : (estimating ? 2 : (self.media?.playing == true ? 2 : 5)))
            self.nextPollAt = Date().addingTimeInterval(gap)
            if self.pendingForce {          // a command arrived while the player was being read: read again now
                self.pendingForce = false
                self.nextPollAt = .distantPast
                DispatchQueue.main.async { self.poll(force: true) }
            }
        }
    }

    /// Prefers something that is playing, and keeps the current choice while it keeps playing (no flip-flopping).
    private func pick(from all: [MediaCandidate]) -> MediaCandidate? {
        func key(_ c: MediaCandidate) -> String { c.provider + "|" + c.info.trackID }
        let playing = all.filter { $0.info.playing }
        if let keep = playing.first(where: { key($0) == lastKey }) { return keep }
        if let first = playing.first { return first }
        if let keep = all.first(where: { key($0) == lastKey }) { return keep }
        return all.first
    }

    /// How far a fresh sample may differ from what the running clock predicts before the clock is corrected (seconds).
    /// Small on purpose: this is what keeps lyrics within a fraction of a second of the music.
    static let driftTolerance = 0.25

    private func publish(_ c: MediaCandidate?, _ all: [MediaCandidate]) {
        current = c
        lastKey = c.map { $0.provider + "|" + $0.info.trackID } ?? ""
        var info = c?.info
        let sampled = c?.sampledAt ?? Date()
        info?.at = (sampled.timeIntervalSince1970 * 1000).rounded()
        var stamp = sampled
        if let n = info, let old = media, old.trackID == n.trackID, old.session == n.session,
           old.playing == n.playing, old.rate == n.rate, old.isAd == n.isAd {
            // where the running clock says the song was at the moment the player was asked
            var expected = old.position + (old.playing ? max(0, sampled.timeIntervalSince(positionStamp)) * old.rate : 0)
            if old.duration > 0 { expected = min(old.duration, expected) }
            // the browser stamps its samples with the page's own clock, so they are exact: hold them to a tighter bar
            let tolerance = (n.source.hasPrefix("YouTube") && !n.estimated) ? 0.12 : Self.driftTolerance
            if abs(n.position - expected) < tolerance {
                // close enough: keep the clock (no republish), but pick up other changes (duration, art, flags)
                var same = n
                same.position = old.position
                same.at = old.at
                if same == old { info = old; stamp = positionStamp }
            }
        }
        if media != info { media = info; positionStamp = stamp }
        ensureArtwork(for: c)
    }

    // MARK: Artwork

    private func ensureArtwork(for c: MediaCandidate?) {
        guard let c = c else { if artwork != nil { artwork = nil }; return }
        let id = c.info.trackID
        if artwork?.id == id { return }
        if let hit = artCache[id] { artwork = hit; return }
        if artLoading == id { return }
        if let t = artFailed[id], Date().timeIntervalSince(t) < 30 { return }
        guard let provider = providers.first(where: { $0.id == c.provider }) else { return }
        artLoading = id
        artQueue.async { [weak self] in
            let img = provider.artwork(c)
            let art = img.flatMap { ArtworkProcessor.make(id: id, image: $0) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.artLoading = nil
                if let art = art {
                    self.artCache[id] = art
                    self.artOrder.append(id)
                    if self.artOrder.count > 8 { self.artCache[self.artOrder.removeFirst()] = nil }
                    if self.current?.info.trackID == id { self.artwork = art }
                } else {
                    self.artFailed[id] = Date()
                    if self.current?.info.trackID == id, self.artwork != nil { self.artwork = nil }
                }
            }
        }
    }

    // MARK: Commands

    func send(name: String, arg: Double?) {
        if let cmd = MediaCommand(name: name, arg: arg) { send(cmd) }
    }

    func send(_ cmd: MediaCommand) {
        guard let c = current, let p = providers.first(where: { $0.id == c.provider }) else { return }
        // optimistic update so the wallpaper reacts at once
        if var m = media {
            switch cmd {
            case .play: m.playing = true
            case .pause: m.playing = false
            case .toggle: m.playing.toggle()
            case .seek(let s): m.position = s
            default: break
            }
            m.at = (Date().timeIntervalSince1970 * 1000).rounded()
            if m != media { media = m; positionStamp = Date() }
        }
        ctlQueue.async { [weak self] in
            _ = p.perform(cmd, on: c)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.poll(force: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self?.poll(force: true) }   // a page needs a moment to switch song
        }
    }
}

// MARK: - Artwork processing

enum ArtworkProcessor {
    /// Downscales to at most 512 px, encodes as JPEG and computes a dominant colour.
    static func make(id: String, image: NSImage) -> MediaArtwork? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        guard w >= 2, h >= 2 else { return nil }
        let scale = min(1, 512 / max(w, h))
        let tw = max(1, Int((w * scale).rounded())), th = max(1, Int((h * scale).rounded()))
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: tw, height: th))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: tw, height: th))
        guard let small = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: small)
        guard let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
        return MediaArtwork(id: id,
                            url: "data:image/jpeg;base64," + jpg.base64EncodedString(),
                            color: dominantColor(of: cg, cs: cs),
                            aspect: Double(w / h))
    }

    /// Saturation-weighted average of an 8x8 thumbnail, so a colourful cover gives a colourful accent.
    private static func dominantColor(of cg: CGImage, cs: CGColorSpace) -> String {
        let n = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        if !drawn { return "#FFFFFF" }
        var r = 0.0, g = 0.0, b = 0.0, wsum = 0.0
        for i in 0..<(n * n) {
            let rr = Double(px[i * 4]) / 255, gg = Double(px[i * 4 + 1]) / 255, bb = Double(px[i * 4 + 2]) / 255
            let mx = max(rr, gg, bb), mn = min(rr, gg, bb)
            let sat = mx == 0 ? 0 : (mx - mn) / mx
            let wgt = 0.05 + sat * mx
            r += rr * wgt; g += gg * wgt; b += bb * wgt; wsum += wgt
        }
        guard wsum > 0 else { return "#FFFFFF" }
        func c(_ v: Double) -> Int { Int(max(0, min(1, v / wsum)) * 255) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }

    /// Synchronous download (call off the main thread). Only HTTP 200 images count.
    static func download(_ s: String) -> NSImage? {
        guard let u = URL(string: s), u.scheme == "https" || u.scheme == "http" else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 6
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        var out: NSImage?
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let d = data, (resp as? HTTPURLResponse)?.statusCode == 200 { out = NSImage(data: d) }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 8)
        return out
    }
}

// MARK: - AppleScript helper

enum OSA {
    static func run(_ source: String, timeout: TimeInterval = 20) -> (out: String?, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return (nil, error.localizedDescription) }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard p.terminationStatus == 0 else { return (nil, e) }
        return (String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), e)
    }

    /// Escapes text for use inside an AppleScript string literal.
    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func explain(_ err: String, app: String) -> String {
        if err.contains("-1743") { return "Not allowed: enable \(app) in System Settings > Privacy & Security > Automation" }
        if err.contains("-600") { return "Not running" }
        let line = err.split(separator: "\n").first.map(String.init) ?? "Could not read \(app)"
        return line
    }
}
