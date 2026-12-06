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
}

/// Finds the lyrics of the song that NowPlayingMonitor reports, from LRCLIB (https://lrclib.net, free, no key).
/// Only the title, artist, album and length are sent. Results (and "no lyrics found") are cached on disk.
final class LyricsMonitor: ObservableObject {
    static let shared = LyricsMonitor()

    @Published private(set) var lyrics: LyricsInfo? = nil
    @Published private(set) var status = "Off"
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
                              duration: $0.duration.rounded(), source: $0.source) }
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.handle(NowPlayingMonitor.shared.media) }
            .store(in: &bag)
        status = enabled ? "Nothing playing" : "Off"
    }

    // MARK: flow

    /// Looks again for the current song, ignoring anything remembered (also forgets an earlier "not found").
    func retry() { currentKey = ""; handle(NowPlayingMonitor.shared.media, fresh: true) }

    private func handle(_ m: MediaInfo?, fresh: Bool = false) {
        guard enabled else {
            if lyrics != nil { lyrics = nil }
            status = "Off"
            return
        }
        guard let m = m, !m.title.isEmpty else {
            currentKey = ""
            if lyrics != nil { lyrics = nil }
            status = "Nothing playing"
            return
        }
        let key = m.trackID + "|" + m.title
        if key == currentKey { return }
        currentKey = key
        if lyrics != nil { lyrics = nil }
        if m.isAd { status = "Ad playing"; return }
        status = "Looking for lyrics…"
        let q = Query(trackID: m.trackID, title: m.title, artist: m.artist, album: m.album,
                      duration: m.duration, source: m.source)
        queue.async { [weak self] in
            guard let self = self else { return }
            let result = self.lookup(q, fresh: fresh)
            DispatchQueue.main.async {
                guard self.currentKey == key else { return }          // the song changed meanwhile
                self.lyrics = result
                if let r = result {
                    self.status = r.instrumental ? "Instrumental" : (r.synced ? "Synced lyrics (\(r.lines.count) lines)" : "Lyrics found, but without timing")
                } else {
                    let (a, t) = Self.clean(artist: m.artist, title: m.title, source: m.source)
                    self.status = "No lyrics found for “\(t.isEmpty ? m.title : t)”" + (a.isEmpty ? "" : " by \(a)")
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

    private func lookup(_ q: Query, fresh: Bool = false) -> LyricsInfo? {
        let cands = Self.candidates(artist: q.artist, title: q.title, source: q.source)
        guard let first = cands.first else { return nil }
        let sig = ("v2|" + first.artist + "|" + first.title + "|" + String(Int(q.duration / 3))).lowercased()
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
        return usable.first(where: { close($0) && !($0.syncedLyrics ?? "").isEmpty })
            ?? usable.first(where: { close($0) })
            ?? usable.first(where: { !($0.syncedLyrics ?? "").isEmpty })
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
        let usable = hits.filter {
            titleOK($0) && (($0.syncedLyrics ?? "").isEmpty == false || ($0.plainLyrics ?? "").isEmpty == false || $0.instrumental == true)
        }
        return usable.first(where: { close($0) && !($0.syncedLyrics ?? "").isEmpty })
            ?? usable.first(where: { !($0.syncedLyrics ?? "").isEmpty })
            ?? usable.first(where: { close($0) })
    }

    private static func build(_ h: Hit, trackID: String) -> LyricsInfo? {
        let plain = h.plainLyrics ?? ""
        if let s = h.syncedLyrics, !s.isEmpty {
            let lines = parseLRC(s)
            if !lines.isEmpty {
                return LyricsInfo(trackID: trackID, synced: true, instrumental: false, lines: lines,
                                  plain: plain, source: "LRCLIB")
            }
        }
        if h.instrumental == true {
            return LyricsInfo(trackID: trackID, synced: false, instrumental: true, lines: [], plain: "", source: "LRCLIB")
        }
        guard !plain.isEmpty else { return nil }
        let lines = plain.split(whereSeparator: \.isNewline).map { LyricLine(t: 0, text: String($0)) }
        return LyricsInfo(trackID: trackID, synced: false, instrumental: false, lines: lines, plain: plain, source: "LRCLIB")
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
