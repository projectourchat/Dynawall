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

    private func handle(_ m: MediaInfo?) {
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
            let result = self.lookup(q)
            DispatchQueue.main.async {
                guard self.currentKey == key else { return }          // the song changed meanwhile
                self.lyrics = result
                if let r = result {
                    self.status = r.instrumental ? "Instrumental" : (r.synced ? "Synced lyrics (\(r.lines.count) lines)" : "Lyrics found, but without timing")
                } else {
                    self.status = "No lyrics found for “\(m.title)”"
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

    private func lookup(_ q: Query) -> LyricsInfo? {
        let (artist, title) = Self.clean(artist: q.artist, title: q.title, source: q.source)
        guard !title.isEmpty else { return nil }
        let sig = (artist + "|" + title + "|" + String(Int(q.duration / 3))).lowercased()
        if var hit = memory[sig] { hit.trackID = q.trackID; return hit }

        let file = cacheFile(sig)
        if let d = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(Cached.self, from: d) {
            if var i = c.info { i.trackID = q.trackID; memory[sig] = i; return i }
            if Date().timeIntervalSince1970 - c.at < 6 * 3600 { return nil }   // "not found" is remembered for 6 hours
        }

        var found: LyricsInfo? = nil
        var reachedServer = false
        if let r = Self.fetchExact(artist: artist, title: title, album: q.album, duration: q.duration, reached: &reachedServer) {
            found = Self.build(r, trackID: q.trackID)
        }
        if found == nil, let r = Self.search(artist: artist, title: title, duration: q.duration, reached: &reachedServer) {
            found = Self.build(r, trackID: q.trackID)
        }
        // don't remember a miss that was only a network problem
        if found != nil || reachedServer {
            let c = Cached(at: Date().timeIntervalSince1970, info: found)
            if let d = try? JSONEncoder().encode(c) { try? d.write(to: file) }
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

    /// YouTube titles are messy ("Artist - Song (Official Video)"); Spotify / Music add "- Remastered" and "(feat. …)".
    static func clean(artist: String, title: String, source: String) -> (String, String) {
        var a = artist.trimmingCharacters(in: .whitespaces)
        var t = title.trimmingCharacters(in: .whitespaces)
        if source.hasPrefix("YouTube") {
            a = a.replacingOccurrences(of: " - Topic", with: "")
            if let r = t.range(of: " - ") {
                a = String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                t = String(t[r.upperBound...])
            }
        }
        let junk = "official|video|audio|lyric|lyrics|visuali[sz]er|hd|hq|4k|mv|m/v|remaster(ed)?|live|explicit"
        t = t.replacingOccurrences(of: "\\s*[\\(\\[【][^\\)\\]】]*(\(junk))[^\\)\\]】]*[\\)\\]】]", with: "",
                                   options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "\\s*[-–]\\s*(\\d{4}\\s*)?(remaster(ed)?|single version|radio edit|live)\\b.*$", with: "",
                                   options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "\\s*[\\(\\[](feat|ft)\\.?[^\\)\\]]*[\\)\\]]", with: "",
                                   options: [.regularExpression, .caseInsensitive])
        return (a, t.trimmingCharacters(in: .whitespaces))
    }
}
