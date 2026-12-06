// Dynawall · by Neoblizz7x
// Native SwiftUI / AppKit / Metal mod architecture (macOS 14+).
// Replaces the legacy WKWebView mod system. All glass is real
// NSVisualEffectView / WindowServer material.

import SwiftUI
import AppKit
import Combine

// MARK: - Permissions & options schema

enum ModPermission: String, Codable, CaseIterable {
    case media
    case audio
    case systemMetrics
    case network
}

struct ModOptionDescriptor: Identifiable {
    let id: String
    let label: String
    let type: String          // "color" | "number" | "bool" | "text" | "choice"
    var def: Scalar? = nil
    var min: Double? = nil
    var max: Double? = nil
    var choices: [String]? = nil   // "value" or "value|Label"
    var showIf: String? = nil      // see ModOption.showIf
    var section: String? = nil     // heading in Settings

    var asOption: ModOption {
        ModOption(id: id, label: label, type: type, def: def, min: min, max: max,
                  choices: choices, showIf: showIf, section: section)
    }
}

// MARK: - Context delivered to every native mod

struct NowPlayingInfo {
    var title: String?
    var artist: String?
    var album: String?
    var artwork: NSImage?
    var progress: Double?     // 0…1 at the moment of `stamp`
    var duration: Double?
    var isPlaying: Bool
    var position: Double?     // seconds at the moment of `stamp`
    var rate: Double = 1      // playback speed
    var stamp: Date = Date()  // when `position` was true

    /// The monitor only republishes the position when it jumps, so anything that draws a clock
    /// has to extrapolate from `stamp`. Call this from a TimelineView.
    func position(at date: Date) -> Double {
        let base = position ?? 0
        guard isPlaying else { return base }
        let p = base + max(0, date.timeIntervalSince(stamp)) * rate
        if let d = duration, d > 0 { return min(d, p) }
        return p
    }
}

/// Synced lyrics for the current track. Times are kept so a view can find the right line for ANY moment
/// (the host does not re-render every frame).
struct LyricsSnapshot {
    var lines: [String] = []
    var times: [Double] = []
    var synced = false
    var state = "idle"          // LyricsMonitor.state
    var offset: Double = 0      // seconds, positive = lines appear earlier

    /// Index of the line that is current at `position` seconds, or -1 before the first line.
    func index(at position: Double) -> Int {
        guard synced, !times.isEmpty else { return -1 }
        let p = position + offset
        var idx = -1
        for i in 0..<times.count {
            if times[i] <= p { idx = i } else { break }
        }
        return idx
    }

    func window(at position: Double) -> (prev: String, cur: String, next: String) {
        let i = index(at: position)
        let prev = (i > 0 && i - 1 < lines.count) ? lines[i - 1] : ""
        let cur = (i >= 0 && i < lines.count) ? lines[i] : ""
        let next = (i + 1 >= 0 && i + 1 < lines.count) ? lines[i + 1] : ""
        return (prev, cur, next)
    }

    /// What to show while there is no current line.
    var placeholder: String {
        switch state {
        case "searching": return "Searching lyrics…"
        case "none": return "No lyrics found"
        case "instrumental": return "♪ Instrumental ♪"
        case "plain": return "These lyrics have no timing"
        case "ad": return "Ad"
        default: return "♪"
        }
    }
}

struct ModContext {
    var size: CGSize
    var options: [String: Any]
    var glass: GlassConfig?
    var media: NowPlayingInfo?
    var lyrics: LyricsSnapshot?
    var audioLevels: [Float]?   // live FFT spectrum, typically 32–64 bands
    var isPaused: Bool = false

    // Typed helpers
    func bool(_ key: String, default d: Bool = false) -> Bool {
        if let b = options[key] as? Bool { return b }
        if let s = options[key] as? String { return s == "true" || s == "1" }
        return d
    }
    func number(_ key: String, default d: Double = 0) -> Double {
        if let n = options[key] as? Double { return n }
        if let n = options[key] as? Int { return Double(n) }
        if let s = options[key] as? String, let n = Double(s) { return n }
        return d
    }
    func string(_ key: String, default d: String = "") -> String {
        (options[key] as? String) ?? d
    }
    func color(_ key: String, default d: Color = .cyan) -> Color {
        if let s = options[key] as? String { return Color(hex: s) }
        return d
    }
}

// MARK: - DynawallMod protocol

protocol DynawallMod {
    static var id: String { get }
    static var name: String { get }
    static var defaultSize: CGSize { get }
    static var optionsSchema: [ModOptionDescriptor] { get }
    static var requiredPermissions: [ModPermission] { get }
    @ViewBuilder static func makeView(context: ModContext) -> AnyView
}

extension DynawallMod {
    static var defaultSize: CGSize { CGSize(width: 420, height: 320) }
    static var optionsSchema: [ModOptionDescriptor] { [] }
    static var requiredPermissions: [ModPermission] { [] }
}

// MARK: - Registry

final class NativeModRegistry {
    static let shared = NativeModRegistry()
    private var mods: [String: any DynawallMod.Type] = [:]

    private init() {
        // Built-in native mods
        register(PlayerCardMod.self)
        register(NeonClockMod.self)
        register(PortsInspectorMod.self)
    }

    func register<M: DynawallMod>(_ type: M.Type) {
        mods[type.id] = type
    }

    func lookup(_ id: String) -> (any DynawallMod.Type)? {
        mods[id]
    }

    var allIDs: [String] { Array(mods.keys).sorted() }

    var all: [(id: String, name: String, size: CGSize)] {
        mods.values.map { (id: $0.id, name: $0.name, size: $0.defaultSize) }
            .sorted { $0.name < $1.name }
    }
}

// MARK: - Live audio spectrum provider (on-demand)

/// Provides smooth 60+ fps FFT levels only while at least one mod requests them.
final class AudioSpectrumProvider: ObservableObject {
    static let shared = AudioSpectrumProvider()
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 64)
    private var consumers = 0
    private var bag = Set<AnyCancellable>()

    private init() {}

    func retain() {
        consumers += 1
        if consumers == 1 { start() }
    }

    func release() {
        consumers = max(0, consumers - 1)
        if consumers == 0 { stop() }
    }

    private func start() {
        // Bridge existing AudioAnalyzer when available
        AudioAnalyzer.shared.$bands
            .receive(on: DispatchQueue.main)
            .sink { [weak self] bands in
                guard let self = self else { return }
                // pad / trim to 64
                var out = [Float](repeating: 0, count: 64)
                let n = min(64, bands.count)
                for i in 0..<n { out[i] = bands[i] }
                self.levels = out
            }
            .store(in: &bag)
    }

    private func stop() {
        bag.removeAll()
        levels = Array(repeating: 0, count: 64)
    }
}
