// Dynawall · by Neoblizz7x
import Foundation
import Combine

struct LyricLine: Codable, Equatable {
    var t: Double          // seconds from the start of the song
    var text: String
}

/// This is what mods see as `vw.lyrics`.
struct LyricsInfo: Codable, Equatable {
    var trackID: String    // matches vw.media.trackID
    var synced: Bool       // true = every line has a time (line-by-line); false = plain text only
    var instrumental: Bool
    var lines: [LyricLine]
    var plain: String
    var source: String
    var duration: Double = 0   // length of the song these lyrics were timed for (seconds), 0 = unknown
}

/// What a lyrics source is asked about.
struct LyricsQuery {
    var trackID: String, title: String, artist: String, album: String
    var duration: Double, source: String
}

/// A place lyrics can come from. Implement this and call `LyricsMonitor.shared.register(_:)` to add one.
/// `lyrics(for:)` runs on a background thread; return nil when the source has nothing for that song.
/// Sources are asked in the order they were registered, before LRCLIB. `LyricsMonitor.info(fromLRC:...)` turns LRC text into a `LyricsInfo`.
protocol LyricsProvider: AnyObject {
    var id: String { get }
    var title: String { get }
    func lyrics(for q: LyricsQuery) -> LyricsInfo?
}

/// Reads `.lrc` (or plain `.txt`) files the user or a mod drops in ~/Library/Application Support/Dynawall/Lyrics/Local/.
/// The file name is "Artist - Title.lrc" or just "Title.lrc" (case, spaces and punctuation do not matter).
final class LocalLRCProvider: LyricsProvider {
    let id = "local"
    let title = "Local .lrc files"

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Dynawall/Lyrics/Local", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private static func norm(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map { Character($0) })
    }

    func lyrics(for q: LyricsQuery) -> LyricsInfo? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil) else { return nil }
        let usable = files.filter { ["lrc", "txt"].contains($0.pathExtension.lowercased()) }
        if usable.isEmpty { return nil }
        var wanted = Set<String>()
        var pairs = LyricsMonitor.candidates(artist: q.artist, title: q.title, source: q.source)
        pairs.append((q.artist, q.title))
        for c in pairs {
            let t = Self.norm(c.title), a = Self.norm(c.artist)
            if t.isEmpty { continue }
            wanted.insert(t); wanted.insert(a + t); wanted.insert(t + a)
        }
        for f in usable where wanted.contains(Self.norm(f.deletingPathExtension().lastPathComponent)) {
            if let text = try? String(contentsOf: f, encoding: .utf8),
               let info = LyricsMonitor.info(fromLRC: text, trackID: q.trackID, source: "Local file", duration: q.duration) {
                return info
            }
        }
        return nil
    }
}

/// Finds the lyrics of the song that NowPlayingMonitor reports, from LRCLIB (https://lrclib.net, free, no key).
/// Only the title, artist, album and length are sent. Results (and "no lyrics found") are cached on disk.
final class LyricsMonitor: ObservableObject {
    static let shared = LyricsMonitor()

    @Published private(set) var lyrics: LyricsInfo? = nil
    @Published private(set) var status = "Off"
    /// Machine-readable version of `status` (mods get it as dy.lyricsState):
    /// "off", "idle" (nothing playing), "searching", "found", "instrumental", "plain" (found, no timing), "none", "ad"
    @Published private(set) var state = "off"
    /// True while synced lyrics are on screen, so the player is asked for its position more often (keeps lines on the beat).
    var wantsFastClock: Bool { enabled && lyrics?.synced == true }
    /// Extra sources, asked before LRCLIB (see `LyricsProvider`). Add yours with `register(_:)`.
    private(set) var providers: [LyricsProvider] = [LocalLRCProvider()]
    /// Lyrics a mod (or other code) supplied for a track; they win over every source until the app quits.
    private var overrides: [String: LyricsInfo] = [:]
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "lyrics.enabled")
            currentKey = ""
            handle(NowPlayingMonitor.shared.media)
        }
    }
    /// Seconds. Positive = lines appear earlier.
    @Published var offset: Double {
        didSet { UserDefaults.standard.set(offset, forKey: "lyrics.offset") }
    }

    private struct Query: Equatable {
        var trackID: String, title: String, artist: String, album: String, duration: Double, source: String
        var isAd = false
    }

    private var bag = Set<AnyCancellable>()
    private var currentKey = ""
    private let queue = DispatchQueue(label: "dynawall.lyrics", qos: .utility)
    private var memory: [String: LyricsInfo] = [:]

    private init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "lyrics.enabled") as? Bool ?? true
        offset = d.double(forKey: "lyrics.offset")
        // only react when the song changes, not on every position update
        NowPlayingMonitor.shared.$media
            .map { m -> Query? in
                m.map { Query(trackID: $0.trackID, title: $0.title, artist: $0.artist, album: $0.album,
                              duration: $0.duration.rounded(), source: $0.source, isAd: $0.isAd) }
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.handle(NowPlayingMonitor.shared.media) }
            .store(in: &bag)
        state = enabled ? "idle" : "off"
        status = enabled ? "Nothing playing" : "Off"
    }

    // MARK: flow

    /// Looks again for the current song, ignoring anything remembered (also forgets an earlier "not found").
    func retry() { currentKey = ""; handle(NowPlayingMonitor.shared.media, fresh: true) }

    /// Adds a lyrics source (main thread). It is asked before LRCLIB for every new song.
    func register(_ p: LyricsProvider) {
        guard !providers.contains(where: { $0.id == p.id }) else { return }
        providers.append(p)
        retry()
    }

    /// Sets the lyrics of one track by hand (used by the mod API `dy.ports.lyrics.provide`).
    /// Shows at once if that track is the one playing, and survives "Search again" until the app quits.
    func provide(_ info: LyricsInfo) {
        guard !info.trackID.isEmpty, info.synced ? !info.lines.isEmpty : true else { return }
        overrides[info.trackID] = info
        if overrides.count > 40, let drop = overrides.keys.first(where: { $0 != info.trackID }) { overrides[drop] = nil }
        if let m = NowPlayingMonitor.shared.media, m.trackID == info.trackID, enabled { apply(info, for: m) }
    }

    /// Forgets a hand-made override and looks the song up normally again.
    func clearOverride(trackID: String) {
        overrides[trackID] = nil
        if NowPlayingMonitor.shared.media?.trackID == trackID { retry() }
    }

    private func setState(_ st: String, _ text: String) { if state != st { state = st }; if status != text { status = text } }

    private func apply(_ r: LyricsInfo, for m: MediaInfo) {
        if m.isAd { return }                       // never show a song's lyrics over an ad
        DurationHints.set(m.trackID, r.duration)   // lets the browser provider end / restart its timeline without scripting
        lyrics = r
        if r.instrumental { setState("instrumental", "Instrumental") }
        else if r.synced { setState("found", "Synced lyrics (\(r.lines.count) lines) · \(r.source)") }
        else { setState("plain", "Lyrics found, but without timing") }
    }

    private func handle(_ m: MediaInfo?, fresh: Bool = false) {
        guard enabled else {
            if lyrics != nil { lyrics = nil }
            setState("off", "Off")
            return
        }
        guard let m = m, !m.title.isEmpty else {
            currentKey = ""
            if lyrics != nil { lyrics = nil }
            setState("idle", "Nothing playing")
            return
        }
        let key = m.trackID + "|" + m.title + (m.isAd ? "|ad" : "")
        if key == currentKey { return }
        currentKey = key
        if lyrics != nil { lyrics = nil }
        if m.isAd { setState("ad", "Ad playing"); return }
        if let o = overrides[m.trackID] { apply(o, for: m); return }
        setState("searching", "Looking for lyrics…")
        let q = Query(trackID: m.trackID, title: m.title, artist: m.artist, album: m.album,
                      duration: m.duration, source: m.source)
        let extra = providers
        queue.async { [weak self] in
            guard let self = self else { return }
            let result = self.lookup(q, fresh: fresh, extra: extra)
            DispatchQueue.main.async {
                guard self.currentKey == key else { return }          // the song changed meanwhile
                if let o = self.overrides[m.trackID] { self.apply(o, for: m); return }   // a mod supplied lyrics meanwhile
                if let r = result {
                    self.apply(r, for: m)
                } else {
                    self.lyrics = nil
                    let (a, t) = Self.clean(artist: m.artist, title: m.title, source: m.source)
                    self.setState("none", "No lyrics found for “\(t.isEmpty ? m.title : t)”" + (a.isEmpty ? "" : " by \(a)"))
                }
            }
        }
    }

    // MARK: lookup (background thread)

    private struct Cached: Codable { var at: Double; var info: LyricsInfo? }

    private var cacheDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Dynawall/Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private func cacheFile(_ sig: String) -> URL {
        var h: UInt64 = 0xcbf29ce484222325
        for b in sig.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return cacheDir.appendingPathComponent(String(h, radix: 16) + ".json")
    }

    private func lookup(_ q: Query, fresh: Bool = false, extra: [LyricsProvider] = []) -> LyricsInfo? {
        // 0. registered sources (local .lrc files, anything added with register(_:)) win over the internet
        let lq = LyricsQuery(trackID: q.trackID, title: q.title, artist: q.artist, album: q.album, duration: q.duration, source: q.source)
        for p in extra {
            if var i = p.lyrics(for: lq) { i.trackID = q.trackID; if i.duration <= 0 { i.duration = q.duration }; return i }
        }
        let cands = Self.candidates(artist: q.artist, title: q.title, source: q.source)
        guard let first = cands.first else { return nil }
        let sig = ("v4|" + first.artist + "|" + first.title + "|" + String(Int(q.duration / 3))).lowercased()
        if !fresh {
            if var hit = memory[sig] { hit.trackID = q.trackID; return hit }
            let file = cacheFile(sig)
            if let d = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(Cached.self, from: d) {
                if var i = c.info { i.trackID = q.trackID; memory[sig] = i; return i }
                if Date().timeIntervalSince1970 - c.at < 30 * 60 { return nil }   // "not found" is remembered for 30 minutes
            }
        }

        var reached = false
        var best: LyricsInfo? = nil                    // plain (untimed) lyrics, used only if nothing is timed
        func consider(_ h: Hit?) -> LyricsInfo? {
            guard let h = h, let info = Self.build(h, trackID: q.trackID) else { return nil }
            if info.synced || info.instrumental { return info }
            if best == nil { best = info }
            return nil
        }

        var found: LyricsInfo? = nil
        // 1. exact lookups and filtered searches for the likeliest (artist, title) readings
        for c in cands.prefix(4) where found == nil {
            if q.duration > 0, !q.album.isEmpty {
                found = consider(Self.fetchExact(artist: c.artist, title: c.title, album: q.album, duration: q.duration, reached: &reached))
            }
            if found == nil {
                found = consider(Self.search(artist: c.artist, title: c.title, duration: q.duration, reached: &reached))
            }
        }
        // 2. free-text search ("artist title"), which forgives an artist that is spelled differently
        if found == nil {
            var queries: [String] = []
            if let c = cands.first { queries.append((c.artist + " " + c.title).trimmingCharacters(in: .whitespaces)) }
            if let c = cands.first, !c.artist.isEmpty { queries.append(c.title) }
            for text in queries where found == nil {
                found = consider(Self.freeSearch(text, wantTitles: cands.map { $0.title }, duration: q.duration, reached: &reached))
            }
        }
        if found == nil { found = best }

        // don't remember a miss that was only a network problem
        if found != nil || reached {
            let c = Cached(at: Date().timeIntervalSince1970, info: found)
            if let d = try? JSONEncoder().encode(c) { try? d.write(to: cacheFile(sig)) }
        }
        if let f = found { memory[sig] = f }
        return found
    }

    // MARK: LRCLIB

    private struct Hit: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    private static func get(_ path: String, _ items: [URLQueryItem], reached: inout Bool) -> Data? {
        var c = URLComponents(string: "https://lrclib.net/api/" + path)
        c?.queryItems = items
        guard let url = c?.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Dynawall/1.0 (macOS live wallpaper)", forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        var out: Data?
        var ok = false
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let h = resp as? HTTPURLResponse { ok = true; if h.statusCode == 200 { out = data } }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 10)
        if ok { reached = true }
        return out
    }

    private static func fetchExact(artist: String, title: String, album: String, duration: Double, reached: inout Bool) -> Hit? {
        var items = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        if !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(duration)))) }
        guard let d = get("get", items, reached: &reached) else { return nil }
        return try? JSONDecoder().decode(Hit.self, from: d)
    }

    private static func search(artist: String, title: String, duration: Double, reached: inout Bool) -> Hit? {
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist_name", value: artist)) }
        guard let d = get("search", items, reached: &reached),
              let hits = try? JSONDecoder().decode([Hit].self, from: d) else { return nil }
        let usable = hits.filter { ($0.syncedLyrics ?? "").isEmpty == false || ($0.plainLyrics ?? "").isEmpty == false || $0.instrumental == true }
        func close(_ h: Hit) -> Bool { duration <= 0 || abs((h.duration ?? 0) - duration) <= 4 }
        // the version whose length is nearest to the song wins (a wrong cut of the song would show lines at the wrong time)
        func nearest(_ list: [Hit]) -> Hit? {
            duration > 0 ? list.min(by: { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }) : list.first
        }
        let synced = usable.filter { !($0.syncedLyrics ?? "").isEmpty }
        return nearest(synced.filter { close($0) })
            ?? nearest(usable.filter { close($0) })
            ?? nearest(synced)
    }

    private static func normalized(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map { Character($0) })
    }

    /// Searches LRCLIB with plain text, and only accepts a hit whose title looks like one of the titles we expect.
    private static func freeSearch(_ text: String, wantTitles: [String], duration: Double, reached: inout Bool) -> Hit? {
        guard !text.isEmpty,
              let d = get("search", [URLQueryItem(name: "q", value: text)], reached: &reached),
              let hits = try? JSONDecoder().decode([Hit].self, from: d) else { return nil }
        let wanted = wantTitles.map(normalized).filter { !$0.isEmpty }
        func titleOK(_ h: Hit) -> Bool {
            let n = normalized(h.trackName ?? "")
            return !n.isEmpty && wanted.contains { $0.contains(n) || n.contains($0) }
        }
        func close(_ h: Hit) -> Bool { duration <= 0 || abs((h.duration ?? 0) - duration) <= 6 }
        func nearest(_ list: [Hit]) -> Hit? {
            duration > 0 ? list.min(by: { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }) : list.first
        }
        let usable = hits.filter {
            titleOK($0) && (($0.syncedLyrics ?? "").isEmpty == false || ($0.plainLyrics ?? "").isEmpty == false || $0.instrumental == true)
        }
        let synced = usable.filter { !($0.syncedLyrics ?? "").isEmpty }
        return nearest(synced.filter { close($0) })
            ?? nearest(synced)
            ?? nearest(usable.filter { close($0) })
    }

    private static func build(_ h: Hit, trackID: String) -> LyricsInfo? {
        let plain = h.plainLyrics ?? ""
        let dur = h.duration ?? 0
        if let s = h.syncedLyrics, !s.isEmpty {
            let lines = parseLRC(s)
            if !lines.isEmpty {
                return LyricsInfo(trackID: trackID, synced: true, instrumental: false, lines: lines,
                                  plain: plain, source: "LRCLIB", duration: dur)
            }
        }
        if h.instrumental == true {
            return LyricsInfo(trackID: trackID, synced: false, instrumental: true, lines: [], plain: "", source: "LRCLIB", duration: dur)
        }
        guard !plain.isEmpty else { return nil }
        let lines = plain.split(whereSeparator: \.isNewline).map { LyricLine(t: 0, text: String($0)) }
        return LyricsInfo(trackID: trackID, synced: false, instrumental: false, lines: lines, plain: plain, source: "LRCLIB", duration: dur)
    }

    /// For lyrics sources: turns LRC text ("[01:23.45] line", or plain text) into a `LyricsInfo`.
    static func info(fromLRC text: String, trackID: String, source: String, duration: Double = 0) -> LyricsInfo? {
        let lines = parseLRC(text)
        if !lines.isEmpty {
            let plain = lines.map { $0.text }.joined(separator: "\n")
            return LyricsInfo(trackID: trackID, synced: true, instrumental: false, lines: lines, plain: plain, source: source, duration: duration)
        }
        let plainLines = text.split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !plainLines.isEmpty else { return nil }
        return LyricsInfo(trackID: trackID, synced: false, instrumental: false,
                          lines: plainLines.map { LyricLine(t: 0, text: $0) },
                          plain: plainLines.joined(separator: "\n"), source: source, duration: duration)
    }

    // MARK: parsing

    /// "[mm:ss.xx] text" lines (several time tags per line are allowed); "[offset:+ms]" is honoured.
    static func parseLRC(_ text: String) -> [LyricLine] {
        var out: [LyricLine] = []
        var offsetMs = 0.0
        for raw in text.split(whereSeparator: \.isNewline) {
            var s = Substring(raw).trimmingCharacters(in: .whitespaces)[...]
            var times: [Double] = []
            var meta = false
            while s.hasPrefix("["), let close = s.firstIndex(of: "]") {
                let tag = String(s[s.index(after: s.startIndex)..<close])
                if let t = parseTime(tag) {
                    times.append(t)
                } else {
                    if tag.lowercased().hasPrefix("offset:") {
                        offsetMs = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                    if times.isEmpty { meta = true }
                    break
                }
                s = s[s.index(after: close)...]
            }
            if meta || times.isEmpty { continue }
            let line = s.trimmingCharacters(in: .whitespaces)
            for t in times { out.append(LyricLine(t: t, text: line)) }
        }
        let shift = offsetMs / 1000
        out = out.map { LyricLine(t: max(0, $0.t - shift), text: $0.text) }
        out.sort { $0.t < $1.t }
        return out
    }

    private static func parseTime(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
        return m * 60 + s
    }

    // MARK: title cleaning

    private static let junkWords = "official|video|audio|lyric|lyrics|visuali[sz]er|visuali[sz]ed|hd|hq|4k|mv|m/v|remaster(ed)?|live|explicit|music|clip|teaser|prod\\.?|produced|out now|full song|full video|with lyrics|animated"

    private static func stripJunk(_ title: String, dashSuffix: Bool = false) -> String {
        var t = title.trimmingCharacters(in: .whitespaces)
        // "(Official Music Video)", "[Lyric Video]", "【MV】", "(Prod. X)"
        t = t.replacingOccurrences(of: "\\s*[\\(\\[【][^\\)\\]】]*\\b(\(junkWords))\\b[^\\)\\]】]*[\\)\\]】]", with: "",
                                   options: [.regularExpression, .caseInsensitive])
        // "- Remastered 2011", "- Single Version", "- Live at …" (not for YouTube, where " - " separates artist and song)
        if dashSuffix { t = t.replacingOccurrences(of: "\\s*[-–]\\s*(\\d{4}\\s*)?(remaster(ed)?|single version|radio edit|live)\\b.*$", with: "",
                                   options: [.regularExpression, .caseInsensitive]) }
        // "(feat. X)", "[ft. X]"
        t = t.replacingOccurrences(of: "\\s*[\\(\\[](feat|ft)\\.?[^\\)\\]]*[\\)\\]]", with: "",
                                   options: [.regularExpression, .caseInsensitive])
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// "A, B" / "A & B" / "A feat. B" / "A x B"  ->  "A"
    private static func leadArtist(_ s: String) -> String {
        var a = s.trimmingCharacters(in: .whitespaces)
        if let r = a.range(of: "\\s*(,|&|\\sx\\s|\\sfeat\\.?\\s|\\sft\\.?\\s|\\sfeaturing\\s|\\swith\\s)", options: [.regularExpression, .caseInsensitive]) {
            a = String(a[..<r.lowerBound])
        }
        return a.trimmingCharacters(in: .whitespaces)
    }

    /// Every sensible (artist, title) reading of what the player reports, best first.
    /// YouTube titles are messy ("Artist, Guest - Artist – Song | Prod. X (Official Music Video) | Label"), so several
    /// readings are tried. Spotify / Apple Music titles only lose "- Remastered" and "(feat. …)".
    static func candidates(artist: String, title: String, source: String) -> [(artist: String, title: String)] {
        var out: [(artist: String, title: String)] = []
        func add(_ a: String, _ t: String) {
            let a2 = a.trimmingCharacters(in: .whitespaces), t2 = t.trimmingCharacters(in: .whitespaces)
            guard !t2.isEmpty else { return }
            if out.contains(where: { $0.artist.lowercased() == a2.lowercased() && $0.title.lowercased() == t2.lowercased() }) { return }
            out.append((a2, t2))
        }
        let channel = artist.replacingOccurrences(of: " - Topic", with: "").trimmingCharacters(in: .whitespaces)
        var t = stripJunk(title)
        guard source.hasPrefix("YouTube") else {
            t = stripJunk(title, dashSuffix: true)
            add(artist, t); add(leadArtist(artist), t)
            return out
        }
        // "Song | Label | Credits": the first part is the song
        for bar in [" | ", " ｜ ", " // "] {
            if let r = t.range(of: bar) { t = String(t[..<r.lowerBound]) }
        }
        t = stripJunk(t)
        let parts = t.replacingOccurrences(of: "\\s+[-–—‒~]\\s+", with: "\u{1F}", options: .regularExpression)
            .components(separatedBy: "\u{1F}")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if parts.count >= 2, let last = parts.last {
            let head = parts[0]
            let rest = parts.dropFirst().joined(separator: " - ")
            add(leadArtist(head), last)            // "Hanumankind, Kalmi - Hanumankind – Big Dawgs"  ->  Hanumankind / Big Dawgs
            add(head, last)
            if parts.count > 2 { add(leadArtist(head), rest) }
            add(leadArtist(channel), last)
            add(last, head)                        // "Song - Artist"
        }
        add(leadArtist(channel), t)
        add(channel, t)
        add("", parts.last ?? t)
        return out
    }

    /// The single best (artist, title) reading, for display and for the cache key.
    static func clean(artist: String, title: String, source: String) -> (String, String) {
        if let c = candidates(artist: artist, title: title, source: source).first { return (c.artist, c.title) }
        return (artist, title)
    }
}
