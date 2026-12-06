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
    let type: String          // "color" | "number" | "bool" | "text"
    var def: Scalar? = nil
    var min: Double? = nil
    var max: Double? = nil
}

// MARK: - Context delivered to every native mod

struct NowPlayingInfo {
    var title: String?
    var artist: String?
    var album: String?
    var artwork: NSImage?
    var progress: Double?     // 0…1
    var duration: Double?
    var isPlaying: Bool
    var position: Double?
}

struct LyricsSnapshot {
    var lines: [String]
    var currentIndex: Int
    var current: String?
    var previous: String?
    var next: String?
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
    static func makeView(context: ModContext) -> AnyView
}

extension DynawallMod {
    static var defaultSize: CGSize { CGSize(width: 420, height: 320) }
    static var optionsSchema: [ModOptionDescriptor] { [] }
    static var requiredPermissions: [ModPermission] { [] }
}

// MARK: - Registry entry (concrete, no existential metatype static calls)

struct NativeModEntry {
    let id: String
    let name: String
    let defaultSize: CGSize
    let makeView: (ModContext) -> AnyView
}

// MARK: - Registry

final class NativeModRegistry {
    static let shared = NativeModRegistry()
    private var entries: [String: NativeModEntry] = [:]

    private init() {
        register(PlayerCardMod.self)
        register(LyricsMod.self)
        register(NeonClockMod.self)
        register(ParticlesMod.self)
        register(AudioVisualizerMod.self)
        register(PortsInspectorMod.self)
    }

    func register<M: DynawallMod>(_ type: M.Type) {
        entries[type.id] = NativeModEntry(
            id: type.id,
            name: type.name,
            defaultSize: type.defaultSize,
            makeView: { type.makeView(context: $0) }
        )
    }

    func lookup(_ id: String) -> NativeModEntry? {
        entries[id]
    }

    var allIDs: [String] { Array(entries.keys).sorted() }

    var all: [(id: String, name: String, size: CGSize)] {
        entries.values
            .map { (id: $0.id, name: $0.name, size: $0.defaultSize) }
            .sorted { $0.name < $1.name }
    }
}

// MARK: - Live audio spectrum provider (on-demand)

/// Provides smooth FFT levels only while at least one mod requests them.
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
        // AudioAnalyzer.bands is [Float] (non-optional)
        AudioAnalyzer.shared.$bands
            .receive(on: DispatchQueue.main)
            .sink { [weak self] bands in
                guard let self else { return }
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
