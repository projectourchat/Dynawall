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

// MARK: - Song lengths learned from lyrics

/// Song lengths that other parts of the app learned (LRCLIB tells the length of the timed lyrics). The browser provider
/// uses them when the browser does not allow scripting, so the timeline has an end and a repeated song can be told apart.
enum DurationHints {
    private static var map: [String: Double] = [:]
    private static let lock = NSLock()
    static func set(_ id: String, _ seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        if map.count > 60 { map.removeAll() }
        map[id] = seconds
    }
    static func get(_ id: String) -> Double {
        lock.lock(); defer { lock.unlock() }
        return map[id] ?? 0
    }
}

// MARK: - YouTube / YouTube Music in a browser

/// Reads the player on a YouTube tab. Chrome-family browsers and Safari are scriptable; Firefox is not.
///
/// With "Allow JavaScript from Apple Events" Dynawall puts a small agent in the page. The agent reads the real player
/// (position, length, paused / buffering, ad, video id) and counts restarts of the same song (`session`), so the
/// timeline, the end time, ads, repeats and the transport buttons are exact. The page's own clock stamps every sample,
/// and once a tab is playing only that tab is asked (fast path), so the position is fresh and cheap to read.
///
/// Without scripting the title and thumbnail still work, "playing" is taken from the sound the browser makes (CoreAudio,
/// no permission needed) and the timeline is counted by Dynawall (`estimated`). Firefox cannot be listed.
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

    private static func isYouTubeURL(_ u: String) -> Bool {
        u.contains("youtube.com/watch") || u.contains("youtube.com/shorts/") || u.contains("youtube.com/live/") || u.contains("music.youtube.com")
    }

    /// The page agent. Runs inside the tab on every read: it installs itself once (event listeners that count song
    /// restarts), then returns the player state as JSON. Single quotes and semicolons only (it is flattened to one line
    /// and sits inside an AppleScript string).
    private let probeJS = #"""
    (function(){
    var d=document,W=window;
    var q=function(s){try{return d.querySelector(s)}catch(e){return null}};
    var v=q('video.html5-main-video')||q('video');
    if(!v)return '';
    var A=W.__dwAgent;
    if(!A||A.ver!==4){A=W.__dwAgent={ver:4,s:0,last:0,el:null}}
    if(A.el!==v){
    A.el=v;A.last=v.currentTime||0;
    var bump=function(){A.s++};
    v.addEventListener('loadstart',bump);
    v.addEventListener('emptied',bump);
    v.addEventListener('ended',bump);
    v.addEventListener('timeupdate',function(){var c=v.currentTime||0;if(c+1.5<A.last&&c<3)A.s++;A.last=c});
    }
    var mp=q('#movie_player');
    var ad=false;
    try{ad=!!(mp&&mp.classList&&mp.classList.contains('ad-showing'))||!!q('.ad-showing')||!!q('.ytp-ad-player-overlay')||!!q('.ytp-ad-player-overlay-layout')||!!(mp&&mp.getAdState&&mp.getAdState()===1)}catch(e){}
    var m=navigator.mediaSession&&navigator.mediaSession.metadata;
    var t=m?m.title:'',a=m?m.artist:'',al=m?m.album:'',art='';
    if(m&&m.artwork&&m.artwork.length)art=m.artwork[m.artwork.length-1].src;
    if(!t){var bt=q('ytmusic-player-bar .title'),bb=q('ytmusic-player-bar .byline');
    if(bt){t=(bt.textContent||'').trim();a=bb?(bb.textContent||'').trim().split(String.fromCharCode(8226))[0].trim():''}}
    var vid='';
    try{var vd=mp&&mp.getVideoData&&mp.getVideoData();if(vd&&vd.video_id)vid=vd.video_id}catch(e){}
    var live=v.duration===Infinity;
    var dur=live?0:v.duration;
    if(!live&&!(isFinite(dur)&&dur>0)){dur=0;
    try{var gd=mp&&mp.getDuration&&mp.getDuration();if(isFinite(gd)&&gd>0)dur=gd}catch(e){}
    if(!dur){var ti=q('ytmusic-player-bar .time-info');
    if(ti){var mm=(ti.textContent||'').split('/');
    if(mm.length>1){var ps=mm[1].trim().split(':'),sec=0;for(var i=0;i<ps.length;i++){sec=sec*60+(parseInt(ps[i],10)||0)}dur=sec}}}}
    return JSON.stringify({t:t,a:a,al:al,art:art,p:v.currentTime||0,d:dur,pa:v.paused,e:v.ended,ad:ad,live:live,n:Date.now(),r:v.playbackRate||1,s:A.s,w:(!v.paused&&(v.readyState<3||v.seeking)),vid:vid,u:location.href});
    })()
    """#

    /// Transport commands, run inside the tab. @CMD@ and @ARG@ are filled in. The page's own buttons are used first (so
    /// YouTube Music's queue and its UI stay in step), the <video> element is the fallback.
    private let controlJS = #"""
    (function(c,x){
    var d=document,q=function(s){try{return d.querySelector(s)}catch(e){return null}};
    var v=q('video.html5-main-video')||q('video');
    var mp=q('#movie_player');
    if(!v)return '';
    var click=function(){for(var i=0;i<arguments.length;i++){var e=q(arguments[i]);
    if(e&&!e.hasAttribute('disabled')&&e.getAttribute('aria-disabled')!=='true'){e.click();return true}}return false};
    var PP=['ytmusic-player-bar #play-pause-button','ytmusic-player-bar .play-pause-button','.ytp-play-button'];
    var seek=function(s){if(mp&&mp.seekTo)mp.seekTo(s,true);else v.currentTime=s};
    if(c==='play'){if(v.paused){if(!click.apply(null,PP))v.play()}}
    else if(c==='pause'){if(!v.paused){if(!click.apply(null,PP))v.pause()}}
    else if(c==='toggle'){if(!click.apply(null,PP)){if(v.paused)v.play();else v.pause()}}
    else if(c==='seek'){seek(x)}
    else if(c==='next'){if(!click('ytmusic-player-bar .next-button','.ytp-next-button')){if(mp&&mp.nextVideo)mp.nextVideo()}}
    else if(c==='previous'){if(v.currentTime>3){seek(0)}
    else if(!click('ytmusic-player-bar .previous-button','.ytp-prev-button')){seek(0)}}
    return 'ok';
    })('@CMD@',@ARG@)
    """#

    private static func oneLine(_ s: String) -> String {
        s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    func isRunning() -> Bool { !runningBrowsers().isEmpty }

    private func isRunning(_ b: Browser) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: b.bundle).isEmpty
    }

    private func runningBrowsers() -> [Browser] { browsers.filter { isRunning($0) } }

    // MARK: Reading

    private struct Probe: Decodable {
        var t: String?; var a: String?; var al: String?; var art: String?
        var p: Double?; var d: Double?; var pa: Bool?; var e: Bool?; var ad: Bool?; var live: Bool?
        var n: Double?      // the page's own Date.now() when it read the position (ms)
        var r: Double?      // playback rate
        var s: Int?         // restart counter of the page agent (a song that starts over gets a new number)
        var w: Bool?        // buffering / seeking: the position is standing still
        var vid: String?    // the video id the player is really on
        var u: String?      // page address
    }

    /// The tab that is being followed. While it plays, only this tab is asked (about once a second).
    private struct Hot { let bundle: String; let wid: String; let key: String; let url: String }
    private var hotTab: Hot?
    private var lastScan = Date.distantPast
    private var durations: [String: Double] = [:]

    private func listScript(_ b: Browser) -> String {
        let js = OSA.quote(Self.oneLine(probeJS))
        let titles = b.safari ? "name of tabs of w" : "title of tabs of w"
        let exec = b.safari ? "do JavaScript \(js) in (tab ti of w)" : "execute (tab ti of w) javascript \(js)"
        var s: [String] = []
        s.append("tell application id \"\(b.bundle)\"")
        s.append("set out to \"\"")
        s.append("set found to 0")
        s.append("repeat with wi from 1 to (count of windows)")
        s.append("try")
        s.append("set w to window wi")
        s.append("set wid to id of w")
        s.append("set us to URL of tabs of w")
        s.append("set ns to \(titles)")
        s.append("set ids to {}")
        if !b.safari { s.append("try"); s.append("set ids to id of tabs of w"); s.append("end try") }
        s.append("repeat with ti from 1 to (count of us)")
        s.append("set u to item ti of us")
        s.append("if u is not missing value and (\(urlTest)) and found < 8 then")
        s.append("set found to found + 1")
        s.append("set tk to \"i\" & ti")
        if !b.safari { s.append("try"); s.append("set tk to \"d\" & (item ti of ids)"); s.append("end try") }
        s.append("set r to \"\"")
        s.append("try")
        s.append("set r to \(exec)")
        s.append("on error e")
        s.append("set r to \"ERR:\" & e")
        s.append("end try")
        s.append("if r is missing value then set r to \"\"")
        s.append("set out to out & wid & \"|||\" & tk & \"|||\" & u & \"|||\" & (item ti of ns) & \"|||\" & r & \"@@@@\"")
        s.append("end if")
        s.append("end repeat")
        s.append("end try")
        s.append("end repeat")
        s.append("return out")
        s.append("end tell")
        return s.joined(separator: "\n")
    }

    private static func intValue(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let i = Int(t) { return i }
        if let d = Double(t.replacingOccurrences(of: ",", with: ".")), d.isFinite, abs(d) < 1e12 { return Int(d.rounded()) }
        return nil
    }

    /// AppleScript reference to one tab: by its id (Chrome family) or by its position (Safari).
    private func tabRef(_ b: Browser, wid: String, key: String) -> String? {
        guard let w = Self.intValue(wid), let k = Self.intValue(String(key.dropFirst())) else { return nil }
        if key.hasPrefix("d") && !b.safari { return "tab id \(k) of window id \(w)" }
        return "tab \(k) of window id \(w)"
    }

    private func execExpr(_ b: Browser, ref: String, js: String) -> String {
        b.safari ? "do JavaScript \(OSA.quote(js)) in (\(ref))" : "execute (\(ref)) javascript \(OSA.quote(js))"
    }

    /// Runs `js` in one tab. Returns "OK:<result>" or "ERR:<reason>".
    private func runInTab(_ b: Browser, ref: String, js: String, timeout: TimeInterval = 8) -> String {
        let src = [
            "tell application id \"\(b.bundle)\"",
            "try",
            "set r to \(execExpr(b, ref: ref, js: js))",
            "if r is missing value then set r to \"\"",
            "return \"OK:\" & r",
            "on error e",
            "return \"ERR:\" & e",
            "end try",
            "end tell"
        ].joined(separator: "\n")
        let r = OSA.run(src, timeout: timeout)
        return r.out ?? ("ERR:" + r.err)
    }

    private func decodeProbe(_ reply: String) -> Probe? {
        guard let data = reply.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Probe.self, from: data)
    }

    private func handleString(_ b: Browser, wid: String, key: String, url: String) -> String {
        b.bundle + "|||" + wid + "|||" + key + "|||" + url
    }

    /// Asks only the followed tab. nil when it is gone, paused or not readable (the caller then looks at every tab).
    private func fastProbe(_ h: Hot) -> MediaCandidate? {
        guard let b = browsers.first(where: { $0.bundle == h.bundle }), isRunning(b),
              let ref = tabRef(b, wid: h.wid, key: h.key) else { return nil }
        let out = runInTab(b, ref: ref, js: Self.oneLine(probeJS), timeout: 6)
        guard out.hasPrefix("OK:") else { return nil }
        let reply = String(out.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty, let probe = decodeProbe(reply) else { return nil }
        let url = probe.u ?? h.url
        guard Self.isYouTubeURL(url) else { return nil }
        guard let c = candidate(browser: b, url: url, tabTitle: "", probe: probe,
                                handle: handleString(b, wid: h.wid, key: h.key, url: url)) else { return nil }
        return (c.info.playing || c.info.isAd) ? c : nil
    }

    func fetch() -> FetchResult {
        if let hot = hotTab, Date().timeIntervalSince(lastScan) < 4, let c = fastProbe(hot) {
            return FetchResult(candidates: [c], note: nil)
        }
        lastScan = Date()
        hotTab = nil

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
                let wid = f[0], key = f[1], url = f[2], tabTitle = f[3]
                let reply = f[4...].joined(separator: "|||").trimmingCharacters(in: .whitespacesAndNewlines)
                let handle = handleString(b, wid: wid, key: key, url: url)
                if reply.isEmpty { continue }                       // a YouTube page with no player
                if reply.hasPrefix("ERR:") {
                    jsBlocked = true
                    if let c = candidate(browser: b, url: url, tabTitle: tabTitle, probe: nil, handle: handle) {
                        result.candidates.append(c)
                    }
                    continue
                }
                guard let probe = decodeProbe(reply) else { continue }
                if let c = candidate(browser: b, url: url, tabTitle: tabTitle, probe: probe, handle: handle) {
                    result.candidates.append(c)
                    if hotTab == nil, c.info.playing || c.info.isAd {
                        hotTab = Hot(bundle: b.bundle, wid: wid, key: key, url: url)
                    }
                }
            }
            if jsBlocked {
                notes.append(b.safari
                    ? "Safari: timeline is estimated and the buttons may not work. For the exact timeline, ads and controls, turn on Allow JavaScript from Apple Events (Develop menu, or Safari Settings > Developer), or press “Turn on browser scripting”"
                    : "\(b.name): timeline is estimated and the buttons may not work. For the exact timeline, ads and controls, turn on View > Developer > Allow JavaScript from Apple Events, or press “Turn on browser scripting”")
            }
        }
        if let first = result.candidates.first {
            let head = first.info.isAd ? "Ad playing (lyrics paused)"
                : ((first.info.playing ? "Playing: " : "Paused: ") + first.info.title)
            result.note = notes.isEmpty ? nil : head + ". " + notes.joined(separator: " · ")
        } else if !notes.isEmpty {
            result.note = notes.joined(separator: " · ")
        } else {
            result.note = "No YouTube tab with a player (Firefox cannot be read)"
        }
        return result
    }

    // MARK: Estimated timeline (browser scripting is off)

    private struct Clock { var pos: Double; var stamp: Date; var running: Bool; var session: Int }
    private var estID = ""
    private var estClock = Clock(pos: 0, stamp: Date(), running: false, session: 0)
    private let clockLock = NSLock()

    /// Counts the seconds a video has been playing. A different video (or the same one coming back later) starts at 0;
    /// time only passes while sound is playing. When the song's length is known (from its lyrics) and the clock runs
    /// past it, the song has started over: the clock wraps and `session` goes up.
    private func estimatedPosition(id: String, playing: Bool, limit: Double) -> (pos: Double, session: Int) {
        clockLock.lock(); defer { clockLock.unlock() }
        let now = Date()
        if id != estID {
            estID = id
            estClock = Clock(pos: playing ? 1 : 0, stamp: now, running: false, session: 0)   // first seen a moment after it started
        }
        var c = estClock
        if c.running { c.pos += now.timeIntervalSince(c.stamp) }
        if limit > 3, c.pos >= limit + 0.5 {
            c.pos = c.pos.truncatingRemainder(dividingBy: limit)
            c.session += 1
        }
        c.stamp = now
        c.running = playing
        estClock = c
        return (c.pos, c.session)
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

    // MARK: Building the candidate

    private func candidate(browser b: Browser, url: String, tabTitle: String, probe: Probe?, handle: String) -> MediaCandidate? {
        let isMusic = url.contains("music.youtube.com")
        let hasJS = probe != nil
        let urlVid = BrowserProvider.videoID(url)
        var sampled = Date()
        // the page's own clock tells exactly when the position was read; ignore it if it is far from ours (odd clocks)
        if let n = probe?.n, n > 0 {
            let d = Date(timeIntervalSince1970: n / 1000)
            if abs(d.timeIntervalSinceNow) < 10 { sampled = d }
        }
        let sourceName = isMusic ? "YouTube Music" : "YouTube"

        // An ad is never reported as the song: no title, no art, no position, not "playing". The timeline and the
        // lyrics stop until the song itself comes back (it has its own track id, so lyrics start clean).
        if probe?.ad == true {
            let info = MediaInfo(source: sourceName, app: b.name, kind: "audio",
                                 title: "Advertisement", artist: "", album: "",
                                 position: 0, duration: 0, playing: false,
                                 trackID: "yt-ad:" + (urlVid ?? "ad"),
                                 url: url, canControl: hasJS, canSeek: false,
                                 isAd: true, estimated: false, rate: 1, live: false)
            return MediaCandidate(info: info, provider: id, artHints: [], handle: handle, sampledAt: sampled)
        }

        // the id of the video the player is really on (the address can lag behind a song change)
        let pageVid = (probe?.vid ?? "").trimmingCharacters(in: .whitespaces)
        let vid: String? = pageVid.isEmpty ? urlVid : pageVid
        var title = (probe?.t ?? "").trimmingCharacters(in: .whitespaces)
        if title.isEmpty { title = BrowserProvider.cleanTitle(tabTitle) }
        let artist = (probe?.a ?? "").trimmingCharacters(in: .whitespaces)
        let live = hasJS && (probe?.live ?? false)
        let trackID = "yt:" + (vid ?? title)

        var playing: Bool
        var position: Double
        var duration: Double
        var session = 0
        if hasJS {
            playing = !(probe?.pa ?? true) && !(probe?.e ?? false)
            if probe?.w == true { playing = false }               // buffering: the song is not moving
            duration = live ? 0 : max(0, probe?.d ?? 0)
            if !live {
                if duration > 0 {
                    if durations.count > 40 { durations.removeAll() }
                    durations[trackID] = duration
                } else if let known = durations[trackID] {
                    duration = known                              // the page reports 0 for a moment while a song loads
                } else {
                    duration = DurationHints.get(trackID)
                }
            }
            position = max(0, probe?.p ?? 0)
            if duration > 0 { position = min(position, duration) }
            session = probe?.s ?? 0
        } else {
            // No scripting: sound decides play / pause and Dynawall counts the position itself.
            playing = isMakingSound(b) ?? false
            let hint = DurationHints.get(trackID)
            let est = estimatedPosition(id: trackID, playing: playing, limit: hint)
            position = est.pos
            session = est.session
            duration = hint
        }
        let rate = min(4, max(0.1, probe?.r ?? 1))
        var info = MediaInfo(source: sourceName, app: b.name,
                             kind: isMusic ? "audio" : "video",
                             title: title, artist: artist, album: (probe?.al ?? ""),
                             position: position, duration: duration,
                             playing: playing,
                             trackID: trackID,
                             url: url, canControl: hasJS, canSeek: hasJS && !live && duration > 0,
                             isAd: false, estimated: !hasJS, rate: hasJS ? rate : 1, live: live)
        info.session = session
        var hints: [String] = []
        if let a = probe?.art, !a.isEmpty { hints.append(a) }
        if let v = vid, !isMusic || hints.isEmpty {
            hints.append("https://i.ytimg.com/vi/\(v)/maxresdefault.jpg")
            hints.append("https://i.ytimg.com/vi/\(v)/mqdefault.jpg")
        }
        return MediaCandidate(info: info, provider: id, artHints: hints, handle: handle, sampledAt: sampled)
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

    private func controlScript(_ cmd: MediaCommand) -> String {
        let name: String, arg: String
        switch cmd {
        case .play: name = "play"; arg = "0"
        case .pause: name = "pause"; arg = "0"
        case .toggle: name = "toggle"; arg = "0"
        case .next: name = "next"; arg = "0"
        case .previous: name = "previous"; arg = "0"
        case .seek(let s): name = "seek"; arg = String(Int(max(0, s)))
        }
        return Self.oneLine(controlJS).replacingOccurrences(of: "@CMD@", with: name).replacingOccurrences(of: "@ARG@", with: arg)
    }

    func perform(_ cmd: MediaCommand, on c: MediaCandidate) -> Bool {
        let h = c.handle.components(separatedBy: "|||")
        guard h.count >= 3, let b = browsers.first(where: { $0.bundle == h[0] }), isRunning(b) else { return false }
        if c.info.canControl {
            let js = controlScript(cmd)
            // 1. the tab by its id: the address changes with every song, so it is not used to find the tab
            if let ref = tabRef(b, wid: h[1], key: h[2]), runInTab(b, ref: ref, js: js).hasPrefix("OK:") { return true }
            // 2. that tab is gone (closed, moved): use the first YouTube tab
            if runInAnyYouTubeTab(b, js: js) { return true }
        }
        // 3. no scripting: the system's media keys, which the playing browser answers
        return sendMediaKey(cmd, playing: c.info.playing)
    }

    private func runInAnyYouTubeTab(_ b: Browser, js: String) -> Bool {
        let src = [
            "tell application id \"\(b.bundle)\"",
            "repeat with wi from 1 to (count of windows)",
            "try",
            "set w to window wi",
            "set us to URL of tabs of w",
            "repeat with ti from 1 to (count of us)",
            "set u to item ti of us",
            "if u is not missing value and (u contains \"youtube.com\") then",
            "set r to \(execExpr(b, ref: "tab ti of w", js: js))",
            "return \"OK:\"",
            "end if",
            "end repeat",
            "end try",
            "end repeat",
            "return \"ERR:missing\"",
            "end tell"
        ].joined(separator: "\n")
        return OSA.run(src).out?.hasPrefix("OK:") == true
    }

    /// Plays the system media key (play / next / previous). Best effort: macOS sends it to the app that is playing.
    private func sendMediaKey(_ cmd: MediaCommand, playing: Bool) -> Bool {
        let key: Int
        switch cmd {
        case .play: if playing { return true }; key = 16
        case .pause: if !playing { return true }; key = 16
        case .toggle: key = 16
        case .next: key = 17
        case .previous: key = 18
        case .seek: return false
        }
        func post(_ down: Bool) {
            let state = down ? 0xA : 0xB
            let data1 = (key << 16) | (state << 8)
            let ev = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                        modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                        timestamp: 0, windowNumber: 0, context: nil,
                                        subtype: 8, data1: data1, data2: -1)
            ev?.cgEvent?.post(tap: .cghidEventTap)
        }
        post(true)
        post(false)
        return true
    }
}
