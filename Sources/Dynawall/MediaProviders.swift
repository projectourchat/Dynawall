// Dynawall · by Neoblizz7x
import AppKit

// MARK: - Apple Music and Spotify (AppleScript)

final class PlayerProvider: MediaProvider {
    static let music = PlayerProvider(id: "music", title: "Apple Music", app: "Music", bundle: "com.apple.Music")
    static let spotify = PlayerProvider(id: "spotify", title: "Spotify", app: "Spotify", bundle: "com.spotify.client")

    let id: String
    let title: String
    private let app: String
    private let bundle: String
    private var isSpotify: Bool { app == "Spotify" }

    private init(id: String, title: String, app: String, bundle: String) {
        self.id = id; self.title = title; self.app = app; self.bundle = bundle
    }

    func isRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
    }

    private func spotifyURL(_ tid: String) -> String {
        let prefix = "spotify:track:"
        guard isSpotify, tid.hasPrefix(prefix) else { return "" }
        return "https://open.spotify.com/track/" + String(tid.dropFirst(prefix.count))
    }

    // Both scripts return: state|||title|||artist|||album|||id|||position|||duration|||artworkURL
    private var script: String {
        if isSpotify {
            return """
            tell application "Spotify"
                if player state is stopped then return "stopped"
                set st to (player state as string)
                set t to current track
                set ar to ""
                try
                    set ar to artwork url of t
                end try
                return st & "|||" & (name of t) & "|||" & (artist of t) & "|||" & (album of t) & "|||" & (id of t) & "|||" & ((player position) as real) & "|||" & (duration of t) & "|||" & ar
            end tell
            """
        }
        return """
        tell application "Music"
            if player state is stopped then return "stopped"
            set st to (player state as string)
            set t to current track
            set d to 0
            try
                set d to duration of t
            end try
            set al to ""
            try
                set al to album of t
            end try
            set pid to ""
            try
                set pid to persistent ID of t
            end try
            return st & "|||" & (name of t) & "|||" & (artist of t) & "|||" & al & "|||" & pid & "|||" & ((player position) as real) & "|||" & (d as real) & "|||"
        end tell
        """
    }

    /// AppleScript prints reals with the system's decimal separator ("12,5" in some languages).
    private static func number(_ s: String) -> Double? {
        Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    func fetch() -> FetchResult {
        let t0 = Date()
        let r = OSA.run(script)
        // the player answers somewhere in the middle of the call (osascript start-up + reply), so the position belongs there
        let sampled = t0.addingTimeInterval(Date().timeIntervalSince(t0) / 2)
        guard let out = r.out else { return FetchResult(candidates: [], note: OSA.explain(r.err, app: title)) }
        if out == "stopped" || out.isEmpty { return FetchResult(candidates: [], note: "Nothing playing") }
        let p = out.components(separatedBy: "|||")
        guard p.count >= 7, let pos = Self.number(p[5]), var dur = Self.number(p[6]) else {
            return FetchResult(candidates: [], note: "Unexpected reply from \(title)")
        }
        if isSpotify { dur /= 1000 }                       // Spotify reports milliseconds
        let tid = p[4].isEmpty ? "\(app):\(p[1])|\(p[2])" : p[4]
        let isAd = isSpotify && tid.hasPrefix("spotify:ad:")
        let art = p.count > 7 ? p[7].trimmingCharacters(in: .whitespaces) : ""
        let info = MediaInfo(source: app, app: app, kind: "audio",
                             title: p[1], artist: p[2], album: p[3],
                             position: pos, duration: dur, playing: p[0] == "playing",
                             trackID: tid, url: spotifyURL(tid),
                             canControl: true, canSeek: dur > 0 && !isAd, isAd: isAd)
        return FetchResult(candidates: [MediaCandidate(info: info, provider: id,
                                                       artHints: art.isEmpty ? [] : [art], handle: "", sampledAt: sampled)],
                           note: nil)
    }

    func artwork(_ c: MediaCandidate) -> NSImage? {
        if isSpotify {
            for u in c.artHints { if let i = ArtworkProcessor.download(u) { return i } }
            return nil
        }
        // Apple Music: write the cover to a temp file, then read it
        let path = NSTemporaryDirectory() + "vw-art-" + UUID().uuidString
        let src = """
        tell application "Music"
            try
                set d to raw data of artwork 1 of current track
            on error
                return ""
            end try
        end tell
        try
            set f to open for access (POSIX file \(OSA.quote(path))) with write permission
            set eof f to 0
            write d to f
            close access f
            return "ok"
        on error
            try
                close access (POSIX file \(OSA.quote(path)))
            end try
            return ""
        end try
        """
        let r = OSA.run(src)
        defer { try? FileManager.default.removeItem(atPath: path) }
        guard r.out == "ok" else { return nil }
        return NSImage(contentsOfFile: path)
    }

    func perform(_ cmd: MediaCommand, on c: MediaCandidate) -> Bool {
        let body: String
        switch cmd {
        case .play: body = "play"
        case .pause: body = "pause"
        case .toggle: body = "playpause"
        case .next: body = "next track"
        case .previous: body = "previous track"
        case .seek(let s): body = "set player position to \(Int(s))"
        }
        return OSA.run("tell application \"\(app)\" to \(body)").out != nil
    }
}

// MARK: - YouTube / YouTube Music in a browser

/// Reads the player on a YouTube tab. Chrome-family browsers and Safari are scriptable; Firefox is not.
/// Exact play state, timeline and controls need "Allow JavaScript from Apple Events" in the browser.
/// Without it the title and thumbnail still work, "playing" is taken from the sound the browser makes (CoreAudio, no
/// permission needed) and the timeline is counted by Dynawall from the moment the video starts (`estimated`), so
/// lyrics keep working. Firefox cannot be listed; use Safari or a Chrome-family browser for YouTube.
final class BrowserProvider: MediaProvider {
    let id = "browser"
    let title = "Browser (YouTube / YouTube Music)"

    private struct Browser { let name: String; let bundle: String; let safari: Bool }
    private let browsers: [Browser] = [
        Browser(name: "Google Chrome", bundle: "com.google.Chrome", safari: false),
        Browser(name: "Brave", bundle: "com.brave.Browser", safari: false),
        Browser(name: "Microsoft Edge", bundle: "com.microsoft.edgemac", safari: false),
        Browser(name: "Arc", bundle: "company.thebrowser.Browser", safari: false),
        Browser(name: "Vivaldi", bundle: "com.vivaldi.Vivaldi", safari: false),
        Browser(name: "Opera", bundle: "com.operasoftware.Opera", safari: false),
        Browser(name: "Chromium", bundle: "org.chromium.Chromium", safari: false),
        Browser(name: "Safari", bundle: "com.apple.Safari", safari: true)
    ]

    /// AppleScript condition that selects the tabs worth probing (a variable `u` holds the tab URL).
    private let urlTest = """
    (u contains "youtube.com/watch") or (u contains "youtube.com/shorts/") or (u contains "youtube.com/live/") or (u contains "music.youtube.com")
    """

    /// Runs inside the tab. Single quotes only, so it can sit inside an AppleScript string.
    private let probeJS = """
    (function(){var v=document.querySelector('video.html5-main-video')||document.querySelector('video');if(!v)return '';var m=navigator.mediaSession&&navigator.mediaSession.metadata,a='';if(m&&m.artwork&&m.artwork.length){a=m.artwork[m.artwork.length-1].src}return JSON.stringify({t:m?m.title:'',a:m?m.artist:'',al:m?m.album:'',art:a,p:v.currentTime||0,d:isFinite(v.duration)?v.duration:0,pa:v.paused,ad:!!document.querySelector('.ad-showing'),live:v.duration===Infinity,n:Date.now(),r:v.playbackRate||1})})()
    """

    func isRunning() -> Bool { !runningBrowsers().isEmpty }

    private func runningBrowsers() -> [Browser] {
        browsers.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundle).isEmpty }
    }

    // MARK: Reading

    private struct Probe: Decodable {
        var t: String?; var a: String?; var al: String?; var art: String?
        var p: Double?; var d: Double?; var pa: Bool?; var ad: Bool?; var live: Bool?
        var n: Double?      // the page's own Date.now() when it read the position (ms)
        var r: Double?      // playback rate
    }

    private func listScript(_ b: Browser) -> String {
        let js = OSA.quote(probeJS)
        let titles = b.safari ? "name of tabs of w" : "title of tabs of w"
        let exec = b.safari ? "do JavaScript \(js) in (tab ti of w)" : "execute (tab ti of w) javascript \(js)"
        return """
        tell application id "\(b.bundle)"
            set out to ""
            set found to 0
            repeat with wi from 1 to (count of windows)
                try
                    set w to window wi
                    set us to URL of tabs of w
                    set ns to \(titles)
                    repeat with ti from 1 to (count of us)
                        set u to item ti of us
                        if u is not missing value and (\(urlTest)) and found < 8 then
                            set found to found + 1
                            set r to ""
                            try
                                set r to \(exec)
                            on error e
                                set r to "ERR:" & e
                            end try
                            set out to out & wi & "|||" & ti & "|||" & u & "|||" & (item ti of ns) & "|||" & r & "@@@@"
                        end if
                    end repeat
                end try
            end repeat
            return out
        end tell
        """
    }

    func fetch() -> FetchResult {
        var result = FetchResult()
        var notes: [String] = []
        for b in runningBrowsers() {
            let r = OSA.run(listScript(b))
            guard let out = r.out else {
                notes.append("\(b.name): " + OSA.explain(r.err, app: b.name))
                continue
            }
            var jsBlocked = false
            for rec in out.components(separatedBy: "@@@@") where !rec.isEmpty {
                let f = rec.components(separatedBy: "|||")
                guard f.count >= 5 else { continue }
                let url = f[2], tabTitle = f[3]
                let reply = f[4...].joined(separator: "|||").trimmingCharacters(in: .whitespacesAndNewlines)
                if reply.isEmpty { continue }                       // a YouTube page with no player
                if reply.hasPrefix("ERR:") {
                    jsBlocked = true
                    if let c = candidate(browser: b, url: url, tabTitle: tabTitle, probe: nil, handle: url) {
                        result.candidates.append(c)
                    }
                    continue
                }
                guard let data = reply.data(using: .utf8),
                      let probe = try? JSONDecoder().decode(Probe.self, from: data) else { continue }
                if let c = candidate(browser: b, url: url, tabTitle: tabTitle, probe: probe, handle: url) {
                    result.candidates.append(c)
                }
            }
            if jsBlocked {
                notes.append(b.safari
                    ? "Safari: timeline is estimated. For the exact one and for controls, turn on Allow JavaScript from Apple Events (Develop menu, or Safari Settings > Developer), or press “Turn on browser scripting”"
                    : "\(b.name): timeline is estimated. For the exact one and for controls, turn on View > Developer > Allow JavaScript from Apple Events, or press “Turn on browser scripting”")
            }
        }
        if let first = result.candidates.first {
            let head = (first.info.playing ? "Playing: " : "Paused: ") + first.info.title
            result.note = notes.isEmpty ? nil : head + ". " + notes.joined(separator: " · ")
        } else if !notes.isEmpty {
            result.note = notes.joined(separator: " · ")
        } else {
            result.note = "No YouTube tab with a player (Firefox cannot be read)"
        }
        return result
    }

    // MARK: Estimated timeline (browser scripting is off)

    private struct Clock { var pos: Double; var stamp: Date; var running: Bool }
    private var clocks: [String: Clock] = [:]
    private var clockOrder: [String] = []
    private let clockLock = NSLock()

    /// Counts the seconds a video has been playing. A new video starts at 0; time only passes while sound is playing.
    private func estimatedPosition(id: String, playing: Bool) -> Double {
        clockLock.lock(); defer { clockLock.unlock() }
        let now = Date()
        var c = clocks[id] ?? Clock(pos: playing ? 1 : 0, stamp: now, running: false)   // first seen a moment after it started
        if clocks[id] == nil {
            clockOrder.append(id)
            if clockOrder.count > 12 { clocks[clockOrder.removeFirst()] = nil }
        }
        if c.running { c.pos += now.timeIntervalSince(c.stamp) }
        c.stamp = now
        c.running = playing
        clocks[id] = c
        return c.pos
    }

    /// Lower-case bundle id prefixes whose sound counts as this browser playing. Safari plays through WebKit's GPU process.
    private func soundPrefixes(_ b: Browser) -> [String] {
        var p = [b.bundle.lowercased()]
        if b.safari { p.append("com.apple.webkit") }
        return p
    }

    private func isMakingSound(_ b: Browser) -> Bool? { AudioActivity.isOutputting(prefixes: soundPrefixes(b)) }

    /// True when any running browser is making sound (nil when macOS cannot tell). Cheap: no scripting involved.
    func isMakingSound() -> Bool? {
        let list = runningBrowsers()
        if list.isEmpty { return false }
        return AudioActivity.isOutputting(prefixes: list.flatMap { soundPrefixes($0) })
    }

    // MARK: Turning scripting on

    /// Clicks "Allow JavaScript from Apple Events" in each running browser's menu (needs Accessibility + Automation
    /// for System Events, which macOS asks for). Returns a message for Settings > Media.
    func enableScripting() -> String {
        let list = runningBrowsers()
        if list.isEmpty { return "Open Safari, Chrome or another browser first." }
        var lines: [String] = []
        let item = "Allow JavaScript from Apple Events"
        for b in list {
            let path = b.safari
                ? "menu item \"\(item)\" of menu 1 of menu bar item \"Develop\" of menu bar 1"
                : "menu item \"\(item)\" of menu 1 of menu item \"Developer\" of menu 1 of menu bar item \"View\" of menu bar 1"
            let src = """
            tell application "System Events"
                tell process \(OSA.quote(b.name))
                    set mi to \(path)
                    if (value of attribute "AXMenuItemMarkChar" of mi) is missing value then
                        click mi
                        return "enabled"
                    end if
                    return "already"
                end tell
            end tell
            """
            let r = OSA.run(src, timeout: 15)
            switch r.out ?? "" {
            case "enabled": lines.append("\(b.name): turned on.")
            case "already": lines.append("\(b.name): already on.")
            default:
                if r.err.contains("-1743") {
                    lines.append("\(b.name): allow Dynawall to control System Events (System Settings > Privacy & Security > Automation).")
                } else if r.err.contains("-25211") || r.err.contains("-1719") || r.err.localizedCaseInsensitiveContains("assistive") {
                    lines.append("\(b.name): allow Dynawall in System Settings > Privacy & Security > Accessibility, then try again.")
                } else if b.safari {
                    lines.append("Safari: turn on the Develop menu (Safari Settings > Advanced > Show features for web developers), then Develop > Allow JavaScript from Apple Events.")
                } else {
                    lines.append("\(b.name): turn on View > Developer > Allow JavaScript from Apple Events yourself.")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func candidate(browser b: Browser, url: String, tabTitle: String, probe: Probe?, handle: String) -> MediaCandidate? {
        let isMusic = url.contains("music.youtube.com")
        let vid = BrowserProvider.videoID(url)
        var title = (probe?.t ?? "").trimmingCharacters(in: .whitespaces)
        if title.isEmpty { title = BrowserProvider.cleanTitle(tabTitle) }
        let artist = (probe?.a ?? "").trimmingCharacters(in: .whitespaces)
        let dur = max(0, probe?.d ?? 0)
        let live = probe?.live ?? false
        let hasJS = probe != nil
        let trackID = "yt:" + (vid ?? title)
        // Without scripting: sound decides play / pause and Dynawall counts the position itself.
        let playing = hasJS ? !(probe?.pa ?? true) : (isMakingSound(b) ?? false)
        let position = hasJS ? max(0, probe?.p ?? 0) : estimatedPosition(id: trackID, playing: playing)
        // the page's own clock tells exactly when the position was read; ignore it if it is far from ours (odd clocks)
        var sampled = Date()
        if let n = probe?.n, n > 0 {
            let d = Date(timeIntervalSince1970: n / 1000)
            if abs(d.timeIntervalSinceNow) < 10 { sampled = d }
        }
        let rate = min(4, max(0.1, probe?.r ?? 1))
        let info = MediaInfo(source: isMusic ? "YouTube Music" : "YouTube", app: b.name,
                             kind: isMusic ? "audio" : "video",
                             title: title, artist: artist, album: (probe?.al ?? ""),
                             position: position, duration: live ? 0 : dur,
                             playing: playing,
                             trackID: trackID,
                             url: url, canControl: hasJS, canSeek: hasJS && !live && dur > 0 && !(probe?.ad ?? false),
                             isAd: probe?.ad ?? false, estimated: !hasJS, rate: hasJS ? rate : 1, live: hasJS && live)
        var hints: [String] = []
        if let a = probe?.art, !a.isEmpty { hints.append(a) }
        if let v = vid, !isMusic || hints.isEmpty {
            hints.append("https://i.ytimg.com/vi/\(v)/maxresdefault.jpg")
            hints.append("https://i.ytimg.com/vi/\(v)/mqdefault.jpg")
        }
        return MediaCandidate(info: info, provider: id, artHints: hints, handle: b.bundle + "|||" + handle, sampledAt: sampled)
    }

    static func videoID(_ url: String) -> String? {
        guard let u = URLComponents(string: url) else { return nil }
        if let v = u.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty { return v }
        let parts = u.path.split(separator: "/").map(String.init)
        if parts.count >= 2, ["shorts", "live", "embed"].contains(parts[0]) { return parts[1] }
        return nil
    }

    static func cleanTitle(_ t: String) -> String {
        var s = t
        if s.hasPrefix("("), let close = s.firstIndex(of: ")"), s[s.index(after: s.startIndex)..<close].allSatisfy({ $0.isNumber }) {
            s = String(s[s.index(after: close)...]).trimmingCharacters(in: .whitespaces)   // "(3) Title" notification counter
        }
        for suffix in [" - YouTube Music", " - YouTube"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
        }
        return s
    }

    func artwork(_ c: MediaCandidate) -> NSImage? {
        for u in c.artHints { if let i = ArtworkProcessor.download(u) { return i } }
        return nil
    }

    // MARK: Commands

    func perform(_ cmd: MediaCommand, on c: MediaCandidate) -> Bool {
        guard c.info.canControl else { return false }
        let h = c.handle.components(separatedBy: "|||")
        guard h.count >= 2, let b = browsers.first(where: { $0.bundle == h[0] }) else { return false }
        let url = h[1...].joined(separator: "|||")

        let name: String, arg: String
        switch cmd {
        case .play: name = "play"; arg = "0"
        case .pause: name = "pause"; arg = "0"
        case .toggle: name = "toggle"; arg = "0"
        case .next: name = "next"; arg = "0"
        case .previous: name = "previous"; arg = "0"
        case .seek(let s): name = "seek"; arg = String(Int(s))
        }
        let js = """
        (function(c,x){var v=document.querySelector('video.html5-main-video')||document.querySelector('video');if(!v)return '';var q=function(s){var e=document.querySelector(s);if(e){e.click();return true}return false};if(c=='play')v.play();else if(c=='pause')v.pause();else if(c=='toggle'){if(v.paused)v.play();else v.pause()}else if(c=='seek')v.currentTime=x;else if(c=='next'){q('ytmusic-player-bar .next-button')||q('.ytp-next-button')}else if(c=='previous'){if(v.currentTime>3){v.currentTime=0}else if(!(q('ytmusic-player-bar .previous-button')||q('.ytp-prev-button'))){v.currentTime=0}}return 'ok'})('\(name)',\(arg))
        """
        let exec = b.safari ? "do JavaScript \(OSA.quote(js)) in (tab ti of w)" : "execute (tab ti of w) javascript \(OSA.quote(js))"
        let titlesProp = "URL of tabs of w"
        let src = """
        tell application id "\(b.bundle)"
            repeat with wi from 1 to (count of windows)
                try
                    set w to window wi
                    set us to \(titlesProp)
                    repeat with ti from 1 to (count of us)
                        if (item ti of us) is \(OSA.quote(url)) then
                            \(exec)
                            return "ok"
                        end if
                    end repeat
                end try
            end repeat
            return "missing"
        end tell
        """
        return OSA.run(src).out == "ok"
    }
}
