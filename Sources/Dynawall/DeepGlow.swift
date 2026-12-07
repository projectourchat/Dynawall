// Dynawall · by Neoblizz7x
// Deep Glow: an app-wide optical bloom for mods (HDR-linear dual-Kawase pyramid in Metal).
//
// A mod asks for it with a `glow` property, exactly like `glass`:
//   scene node:    { "type": "text", "text": "12:00", "glow": "neon" }
//                  { "type": "shape", ..., "glow": { "preset": "neon", "radius": 40, "tint": "#44CCFF" } }
//                  { ..., "glow": true }      // follow the glow look the user / manifest chose for this mod
//   manifest.json: "glow": "soft"             // default look for the whole mod (the user can change it in Settings)
//
// This file is only the configuration. The Metal side is DeepGlowMetal.swift, the SwiftUI side is DeepGlowView.swift.

import SwiftUI
import AppKit

enum GlowTone: String, Codable, CaseIterable, Identifiable {
    case aces, reinhard
    var id: String { rawValue }
    var title: String { self == .aces ? "ACES filmic" : "Reinhard (Jodie)" }
}

enum GlowBlend: String, Codable, CaseIterable, Identifiable {
    case add, screen
    var id: String { rawValue }
    var title: String { self == .add ? "Soft additive" : "Screen" }
}

/// Settings > Performance > Glow quality: how many pixels the glow is computed with, per point.
/// (The halo is blurry by nature, so a low value is hardly visible, but it is much cheaper on an Intel GPU.)
enum GlowQuality {
    static let names = ["off", "efficient", "balanced", "crisp"]
    static func scale(_ name: String) -> Double {
        switch name {
        case "efficient": return 0.5
        case "crisp": return 1.0
        default: return 0.75
        }
    }
}

/// One glow look. `intensity` 0 means off.
struct ModGlow: Codable, Equatable {
    var threshold = 0.35      // linear-light luminance above which things glow (0…1.5)
    var knee = 0.5            // softness of the threshold edge (0 = hard, 1 = very soft)
    var intensity = 1.0       // exposure of the halo (0 = off … 8)
    var radius = 24.0         // how far the halo reaches, in points (so 1x / 2x / 3x screens look the same)
    var falloff = 0.5         // 0.5 = physical inverse-square; lower = hazier / wider; higher = tighter
    var anamorphic = 0.0      // -1…1: > 0 stretches the halo into a horizontal streak, < 0 a vertical one
    var chroma = 0.0          // 0…1 chromatic aberration (red / blue fringes) in the halo
    var dirt = 0.0            // 0…1 lens dirt: dust that lights up only near bright things
    var tint = "#FFFFFF"      // multiplies the halo colour (white keeps the colour of the content)
    var tone: GlowTone = .aces
    var blend: GlowBlend = .add

    var isOn: Bool { intensity > 0.001 }
    static var off: ModGlow { var g = ModGlow(); g.intensity = 0; return g }

    enum CodingKeys: String, CodingKey {
        case threshold, knee, intensity, radius, falloff, anamorphic, chroma, dirt, tint, tone, blend
    }

    init() {}

    /// Accepts `true` / `false`, a preset name ("neon"), or an object (optionally with "preset" as its starting point).
    init(from d: Decoder) throws {
        if let one = try? d.singleValueContainer() {
            if let b = try? one.decode(Bool.self) { self = b ? ModGlow.soft : ModGlow.off; return }
            if let s = try? one.decode(String.self) { self = ModGlow.preset(s) ?? ModGlow.soft; return }
            if let dict = try? one.decode([String: Scalar].self) {
                self = ModGlow(dict: dict.mapValues { $0.any })
                return
            }
        }
        self = ModGlow()
    }

    /// From a scene node's `glow` object. Wrong types are ignored; numbers are clamped.
    init(dict: [String: Any]) {
        var g = ModGlow()
        if let p = dict["preset"] as? String, let base = ModGlow.preset(p) { g = base }
        func num(_ k: String) -> Double? {
            guard let v = dict[k] as? Double, v.isFinite else { return nil }
            return v
        }
        if let v = num("threshold") { g.threshold = min(1.5, max(0, v)) }
        if let v = num("knee") { g.knee = min(1, max(0, v)) }
        if let v = num("intensity") { g.intensity = min(8, max(0, v)) }
        if let v = num("radius") { g.radius = min(200, max(2, v)) }
        if let v = num("falloff") { g.falloff = min(1, max(0, v)) }
        if let v = num("anamorphic") { g.anamorphic = min(1, max(-1, v)) }
        if let v = num("chroma") { g.chroma = min(1, max(0, v)) }
        if let v = num("dirt") { g.dirt = min(1, max(0, v)) }
        if let s = dict["tint"] as? String { g.tint = s }
        if let s = dict["tone"] as? String, let t = GlowTone(rawValue: s) { g.tone = t }
        if let s = dict["blend"] as? String, let b = GlowBlend(rawValue: s) { g.blend = b }
        self = g
    }

    // MARK: presets

    static let presetNames = ["soft", "neon", "cinematic", "streak", "dreamy"]
    static var soft: ModGlow { ModGlow() }

    static func preset(_ name: String) -> ModGlow? {
        var g = ModGlow()
        switch name.lowercased() {
        case "soft": break
        case "neon":
            g.threshold = 0.2; g.knee = 0.6; g.intensity = 1.6; g.radius = 30; g.falloff = 0.4; g.chroma = 0.12
        case "cinematic":
            g.threshold = 0.5; g.intensity = 1.4; g.radius = 48; g.falloff = 0.45
            g.anamorphic = 0.6; g.chroma = 0.25; g.dirt = 0.35
        case "streak":
            g.threshold = 0.45; g.intensity = 1.3; g.radius = 40; g.anamorphic = 0.9
        case "dreamy":
            g.threshold = 0.1; g.knee = 0.8; g.intensity = 0.9; g.radius = 64; g.falloff = 0.25
        default: return nil
        }
        return g
    }

    // MARK: geometry

    /// Horizontal / vertical stretch of the sampling pattern (1 = round).
    var stretch: (x: Double, y: Double) {
        anamorphic >= 0 ? (1 + 2 * anamorphic, 1) : (1, 1 - 2 * anamorphic)
    }

    /// Room the halo needs around the node it glows (points). Without it the glow would be cut off at the node's edge.
    func margin() -> CGSize {
        let m = min(240, max(8, radius * 1.5))
        let s = stretch
        return CGSize(width: min(400, m * s.x), height: min(400, m * s.y))
    }
}

// MARK: - Settings controls

struct GlowControls: View {
    @Binding var glow: ModGlow?
    /// The mod's manifest default (the first edit starts from it).
    var base: ModGlow? = nil
    @State private var open = false

    private var current: ModGlow { glow ?? base ?? ModGlow.off }

    private func bind<T>(_ kp: WritableKeyPath<ModGlow, T>) -> Binding<T> {
        Binding(get: { current[keyPath: kp] },
                set: { v in
                    var g = current
                    g[keyPath: kp] = v
                    glow = g
                })
    }

    private var enabled: Binding<Bool> {
        Binding(get: { current.isOn },
                set: { on in
                    var g = current
                    g.intensity = on ? max(0.3, g.intensity > 0.001 ? g.intensity : (base?.intensity ?? 1)) : 0
                    glow = g
                })
    }

    var body: some View {
        DisclosureGroup("Glow", isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Toggle("Deep Glow", isOn: enabled)
                    Spacer()
                    Menu("Preset") {
                        ForEach(ModGlow.presetNames, id: \.self) { n in
                            Button(n.capitalized) { glow = ModGlow.preset(n) }
                        }
                    }
                    .fixedSize()
                    Button("Reset") { glow = nil }.disabled(glow == nil)
                }
                if current.isOn {
                    row("Intensity", bind(\.intensity), 0...4, "%.2f")
                    row("Threshold", bind(\.threshold), 0...1, "%.2f")
                    row("Knee", bind(\.knee), 0...1, "%.2f")
                    row("Radius", bind(\.radius), 2...120, "%.0f pt")
                    row("Falloff", bind(\.falloff), 0...1, "%.2f")
                    row("Anamorphic", bind(\.anamorphic), -1...1, "%.2f")
                    row("Chromatic", bind(\.chroma), 0...1, "%.2f")
                    row("Lens dirt", bind(\.dirt), 0...1, "%.2f")
                    HStack {
                        ColorPicker("Tint", selection: Binding(get: { Color(hex: current.tint) },
                                                               set: { c in var g = current; g.tint = c.hex; glow = g }))
                    }
                    Picker("Tone map", selection: bind(\.tone)) {
                        ForEach(GlowTone.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(SegmentedPickerStyle())
                    Picker("Blend", selection: bind(\.blend)) {
                        ForEach(GlowBlend.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(SegmentedPickerStyle())
                    Text("A GPU bloom made from the mod's own bright parts. Falloff 0.5 is physical inverse-square. Quality and an off switch for every mod: Settings > Performance.")
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.top, 4)
        }
    }

    private func row(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ format: String) -> some View {
        HStack {
            Text(label).frame(width: 84, alignment: .leading)
            Slider(value: v, in: r)
            Text(String(format: format, v.wrappedValue)).frame(width: 58, alignment: .trailing).foregroundColor(.secondary)
        }
    }
}
