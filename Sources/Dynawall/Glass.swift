// Dynawall · by Neoblizz7x
// Native macOS frosted-glass UI (Sonoma 14 → latest) + shared material model.
// System backend: NSVisualEffectView / WindowServer single-pass backdrop.
// Liquid backend (Stage 3+): custom Metal optical pipeline (see GlassRenderer.swift).
// Material definitions (GlassConfig / GlassStyle) are shared by both backends.

import SwiftUI
import AppKit

enum GlassStyle: String, Codable, CaseIterable, Identifiable {
    case off, frosted, bright, liquid
    /// Stage 5 material presets (Liquid Engine; system backend uses closest native look).
    case crystal, water, prismatic, smoked, iridescent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off:        return "Off"
        case .frosted:    return "Frosted"
        case .bright:     return "Bright frosted"
        case .liquid:     return "Liquid"
        case .crystal:    return "Crystal"
        case .water:      return "Water"
        case .prismatic:  return "Prismatic"
        case .smoked:     return "Smoked"
        case .iridescent: return "Iridescent"
        }
    }
    var isAdvancedMaterial: Bool {
        switch self {
        case .crystal, .water, .prismatic, .smoked, .iridescent: return true
        default: return false
        }
    }
}

/// One glass look. Used by the built-in widgets and by native mods.
struct GlassConfig: Codable, Equatable {
    var style: GlassStyle = .off
    var blur = 1.0            // 0…1 → system material strength / alpha
    var tint = "#FFFFFF"
    var tintOpacity = 0.12
    var corner = 28.0
    var border = 0.6          // 0…1 edge line strength
    var padding = 22.0
    var highlight = 0.7       // liquid: bright light rim
    var glow = 0.5            // liquid: soft light halo around the letters
    var panel = false         // also draw a glass box behind (off by default)
    // API 5 optical overrides. nil means use the selected preset defaults.
    var opticalIOR: Double? = nil
    var opticalThickness: Double? = nil
    var opticalRefraction: Double? = nil
    var opticalFresnel: Double? = nil
    var opticalDispersion: Double? = nil
    var opticalRoughness: Double? = nil
    var opticalFluidIntensity: Double? = nil
    var opticalFluidSpeed: Double? = nil
    var opticalCaustics: Double? = nil
    var opticalEdgeLight: Double? = nil

    var isOn: Bool { style != .off }

    enum CodingKeys: String, CodingKey {
        case style, blur, tint, tintOpacity, corner, border, padding, highlight, glow, panel
        case opticalIOR, opticalThickness, opticalRefraction, opticalFresnel, opticalDispersion
        case opticalRoughness, opticalFluidIntensity, opticalFluidSpeed, opticalCaustics, opticalEdgeLight
    }

    init() {}

    /// Accepts a full object, or just a style name ("liquid") in a mod manifest.
    /// Missing keys use the style's preset.
    init(from d: Decoder) throws {
        if let one = try? d.singleValueContainer() {
            if let s = try? one.decode(String.self) {
                self = GlassConfig.preset(GlassStyle(rawValue: s) ?? .frosted)
                return
            }
            if let b = try? one.decode(Bool.self) {
                self = GlassConfig.preset(b ? .frosted : .off)
                return
            }
        }
        let c = try d.container(keyedBy: CodingKeys.self)
        let st = (try? c.decode(GlassStyle.self, forKey: .style)) ?? .frosted
        var g = GlassConfig.preset(st)
        g.blur         = (try? c.decode(Double.self, forKey: .blur))         ?? g.blur
        g.tint         = (try? c.decode(String.self, forKey: .tint))         ?? g.tint
        g.tintOpacity  = (try? c.decode(Double.self, forKey: .tintOpacity))  ?? g.tintOpacity
        g.corner       = (try? c.decode(Double.self, forKey: .corner))       ?? g.corner
        g.border       = (try? c.decode(Double.self, forKey: .border))       ?? g.border
        g.padding      = (try? c.decode(Double.self, forKey: .padding))      ?? g.padding
        g.highlight    = (try? c.decode(Double.self, forKey: .highlight))    ?? g.highlight
        g.glow         = (try? c.decode(Double.self, forKey: .glow))         ?? g.glow
        g.panel        = (try? c.decode(Bool.self,   forKey: .panel))        ?? g.panel
        g.opticalIOR = try? c.decode(Double.self, forKey: .opticalIOR)
        g.opticalThickness = try? c.decode(Double.self, forKey: .opticalThickness)
        g.opticalRefraction = try? c.decode(Double.self, forKey: .opticalRefraction)
        g.opticalFresnel = try? c.decode(Double.self, forKey: .opticalFresnel)
        g.opticalDispersion = try? c.decode(Double.self, forKey: .opticalDispersion)
        g.opticalRoughness = try? c.decode(Double.self, forKey: .opticalRoughness)
        g.opticalFluidIntensity = try? c.decode(Double.self, forKey: .opticalFluidIntensity)
        g.opticalFluidSpeed = try? c.decode(Double.self, forKey: .opticalFluidSpeed)
        g.opticalCaustics = try? c.decode(Double.self, forKey: .opticalCaustics)
        g.opticalEdgeLight = try? c.decode(Double.self, forKey: .opticalEdgeLight)
        self = g
    }

    static func preset(_ s: GlassStyle) -> GlassConfig {
        var g = GlassConfig()
        g.style = s
        switch s {
        case .off:
            break
        case .frosted:
            g.tint = "#D8E4F0"; g.tintOpacity = 0.22; g.corner = 24; g.border = 0.55
        case .bright:
            g.tint = "#FFFFFF"; g.tintOpacity = 0.38; g.corner = 26; g.border = 0.75
        case .liquid:
            g.tint = "#FFFFFF"; g.tintOpacity = 0.12; g.corner = 34; g.border = 0.85
            g.blur = 0.9; g.highlight = 0.9; g.glow = 0.55
        case .crystal:
            g.tint = "#E8F4FF"; g.tintOpacity = 0.08; g.corner = 22; g.border = 0.9
            g.blur = 0.35; g.highlight = 1.0; g.glow = 0.3
        case .water:
            g.tint = "#C8E8FF"; g.tintOpacity = 0.10; g.corner = 30; g.border = 0.7
            g.blur = 0.55; g.highlight = 0.85; g.glow = 0.4
        case .prismatic:
            g.tint = "#FFFFFF"; g.tintOpacity = 0.06; g.corner = 20; g.border = 0.95
            g.blur = 0.25; g.highlight = 1.0; g.glow = 0.35
        case .smoked:
            g.tint = "#1A1A22"; g.tintOpacity = 0.55; g.corner = 26; g.border = 0.5
            g.blur = 0.75; g.highlight = 0.4; g.glow = 0.15
        case .iridescent:
            g.tint = "#F0E8FF"; g.tintOpacity = 0.12; g.corner = 28; g.border = 0.85
            g.blur = 0.4; g.highlight = 0.95; g.glow = 0.5
        }
        return g
    }
}

// MARK: - Glyph glass (text / symbols filled with system frosted glass)

/// Glass that fills the letters / symbols themselves: the system backdrop
/// blur is masked by the text shape, with a light rim on the upper-left
/// edges and a dark rim on the lower-right edges (bevel).
struct GlassGlyphs: View {
    let cfg: GlassConfig
    let text: String
    let font: Font
    var edgeWidth: CGFloat = 1
    var preference: GlassRendererPreference = .inherit
    @ObservedObject private var settingsStore = SettingsStore.shared

    private func label() -> Text { Text(text).font(font) }

    /// Only the part of the text that is not covered by a copy of itself
    /// shifted by (dx, dy): a thin edge.
    private func rim(_ color: Color, dx: CGFloat, dy: CGFloat) -> some View {
        label().foregroundColor(color)
            .mask(ZStack {
                Rectangle()
                label().offset(x: dx, y: dy).blendMode(.destinationOut)
            }.compositingGroup())
    }

    var body: some View {
        if !settingsStore.glass.enabled || settingsStore.glass.renderer == .none || preference == .none {
            label().foregroundColor(Color.white)
        } else {
        let dark   = cfg.style == .frosted || cfg.style == .smoked
        let liquid = cfg.style == .liquid || cfg.style.isAdvancedMaterial
        ZStack {
            if liquid && cfg.glow > 0 {
                label()
                    .foregroundColor(Color.white.opacity(0.35 * cfg.glow))
                    .blur(radius: 5)
            }
            ZStack {
                // System WindowServer blur + vibrancy
                GlassBlur(dark: dark, blur: cfg.blur, style: cfg.style)
                // Configurable surface tint on top of the system material
                Color(hex: cfg.tint).opacity(cfg.tintOpacity)
                if liquid {
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.48),
                            Color.white.opacity(0.06)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .mask(label())

            // Bevel rims
            rim(Color.white.opacity(min(1, (dark ? 0.45 : 0.9) * cfg.highlight * (0.35 + cfg.border))),
                dx: edgeWidth, dy: edgeWidth)
            rim(Color.black.opacity(0.28 * cfg.border),
                dx: -edgeWidth, dy: -edgeWidth)
        }
        }
    }
}

// MARK: - Panel glass (optional rounded glass box behind content)

/// Optional glass box (only when “Also show a glass panel” is on).
struct SystemGlassBackground: View {
    let cfg: GlassConfig

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(cfg.corner), style: .continuous)
        ZStack {
            // Native system material, clipped to the continuous rounded rect
            GlassBlur(dark: cfg.style == .frosted || cfg.style == .smoked, blur: cfg.blur, style: cfg.style)
                .clipShape(shape)

            // Tint overlay
            shape.fill(Color(hex: cfg.tint).opacity(cfg.tintOpacity))

            if cfg.style == .liquid || cfg.style.isAdvancedMaterial {
                // Soft sheen + inner light gathering + bright bevel rim
                shape.fill(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.22),
                            Color.white.opacity(0.02)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                shape.stroke(Color.white.opacity(0.4 * cfg.glow), lineWidth: 11)
                    .blur(radius: 8)
                    .clipShape(shape)
                shape.strokeBorder(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.92 * cfg.highlight),
                            Color.white.opacity(0.05),
                            Color.white.opacity(0.45 * cfg.highlight)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.7 + 1.3 * CGFloat(cfg.border)
                )
            } else {
                let edge = cfg.style == .frosted ? 0.16 : 0.5
                shape.strokeBorder(Color.white.opacity(edge * cfg.border), lineWidth: 1)
            }
        }
    }
}

// MARK: - Settings controls

/// Style picker and sliders, reused by widgets and mods.
struct GlassControls: View {
    @Binding var glass: GlassConfig?
    var defaultPadding: Double = 22

    private var cfg: GlassConfig { glass ?? GlassConfig() }

    private func bind<T>(_ kp: WritableKeyPath<GlassConfig, T>) -> Binding<T> {
        Binding(get: { cfg[keyPath: kp] },
                set: { v in var c = cfg; c[keyPath: kp] = v; glass = c })
    }

    private func setStyle(_ s: GlassStyle) {
        var c = GlassConfig.preset(s)
        c.padding = defaultPadding
        glass = c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Glass", selection: Binding(get: { cfg.style }, set: { setStyle($0) })) {
                ForEach(GlassStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(SegmentedPickerStyle())

            if cfg.isOn {
                Text("Material look for this surface. Global renderer (Settings → Performance → Glass Rendering) chooses System or Liquid Engine.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                slider("Strength", bind(\.blur), 0...1)
                HStack {
                    ColorPicker("Tint", selection: Binding(
                        get: { Color(hex: cfg.tint) },
                        set: { c in
                            var g = cfg
                            g.tint = c.hex
                            glass = g
                        }))
                    Slider(value: bind(\.tintOpacity), in: 0...0.7)
                    Text(String(format: "%.0f%%", cfg.tintOpacity * 100))
                        .frame(width: 36, alignment: .trailing)
                        .foregroundColor(.secondary)
                }
                slider("Corner", bind(\.corner), 8...48)
                slider("Border", bind(\.border), 0...1)
                if cfg.style == .liquid || cfg.style.isAdvancedMaterial {
                    slider("Highlight", bind(\.highlight), 0...1)
                    slider("Glow", bind(\.glow), 0...1)
                }
                Toggle("Also show a glass panel", isOn: bind(\.panel))
                if cfg.panel {
                    slider("Padding", bind(\.padding), 8...48)
                }
                Button("Reset to \(cfg.style.title) preset") { setStyle(cfg.style) }
            }
        }
    }

    private func slider(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).frame(width: 90, alignment: .leading)
            Slider(value: v, in: r)
        }
    }
}

// MARK: - Shared glass panel entry point

/// All legacy panel call sites route through the universal renderer. Keeping this
/// wrapper preserves source compatibility for built-in and third-party app code.
struct GlassBackground: View {
    let cfg: GlassConfig
    var preference: GlassRendererPreference = .inherit
    var body: some View { UnifiedGlassBackground(material: cfg, preference: preference) }
}

// MARK: - Unified glass panel (system or liquid)

/// Chooses System Frosted or Liquid Engine based on the central resolver.
/// Existing call sites can keep using `GlassBackground`; new code can use this
/// when they want automatic backend selection.
struct UnifiedGlassBackground: View {
    let material: GlassConfig
    var preference: GlassRendererPreference = .inherit
    @ObservedObject private var rendererManager = GlassRendererManager.shared
    @ObservedObject private var settingsStore = SettingsStore.shared
    @State private var surfaceID = UUID()

    var body: some View {
        let resolved = rendererManager.resolve(material: material, preference: preference)
        Group {
            if !settingsStore.glass.enabled || settingsStore.glass.renderer == .none || preference == .none || !material.isOn {
                Color.clear
            } else if let cfg = resolved, cfg.renderer == .liquid, LiquidGlassEngine.shared != nil {
                LiquidGlassView(configuration: cfg, surfaceID: surfaceID)
                    .clipShape(RoundedRectangle(cornerRadius: CGFloat(material.corner), style: .continuous))
            } else if let cfg = resolved, cfg.renderer == .system {
                SystemGlassBackground(cfg: cfg.material)
            } else {
                // Explicitly unavailable/disabled configurations must not silently become native glass.
                Color.clear
            }
        }
    }
}
