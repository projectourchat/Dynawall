import SwiftUI
import AppKit

enum GlassStyle: String, Codable, CaseIterable, Identifiable {
    case off, frosted, bright, liquid
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .frosted: return "Frosted"
        case .bright: return "Bright frosted"
        case .liquid: return "Liquid"
        }
    }
}

/// One glass look. Used by the built-in widgets and by mods (a mod instance gets a native glass panel behind it,
/// because a web view cannot blur the wallpaper that lies outside of it).
struct GlassConfig: Codable, Equatable {
    var style: GlassStyle = .off
    var blur = 1.0            // 0...1, how strongly the wallpaper behind is blurred
    var tint = "#FFFFFF"
    var tintOpacity = 0.12
    var corner = 28.0
    var border = 0.6          // 0...1 edge line strength
    var padding = 22.0
    var highlight = 0.7       // liquid: bright light rim
    var glow = 0.5            // liquid: soft glow along the inside edge

    var isOn: Bool { style != .off }

    enum CodingKeys: String, CodingKey { case style, blur, tint, tintOpacity, corner, border, padding, highlight, glow }

    init() {}

    /// Accepts a full object, or just a style name ("liquid") in a mod manifest. Missing keys use the style's preset.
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
        g.blur = (try? c.decode(Double.self, forKey: .blur)) ?? g.blur
        g.tint = (try? c.decode(String.self, forKey: .tint)) ?? g.tint
        g.tintOpacity = (try? c.decode(Double.self, forKey: .tintOpacity)) ?? g.tintOpacity
        g.corner = (try? c.decode(Double.self, forKey: .corner)) ?? g.corner
        g.border = (try? c.decode(Double.self, forKey: .border)) ?? g.border
        g.padding = (try? c.decode(Double.self, forKey: .padding)) ?? g.padding
        g.highlight = (try? c.decode(Double.self, forKey: .highlight)) ?? g.highlight
        g.glow = (try? c.decode(Double.self, forKey: .glow)) ?? g.glow
        self = g
    }

    static func preset(_ s: GlassStyle) -> GlassConfig {
        var g = GlassConfig()
        g.style = s
        switch s {
        case .off:
            break
        case .frosted:
            g.tint = "#10151C"; g.tintOpacity = 0.35; g.corner = 24; g.border = 0.6
        case .bright:
            g.tint = "#FFFFFF"; g.tintOpacity = 0.38; g.corner = 26; g.border = 0.8
        case .liquid:
            g.tint = "#FFFFFF"; g.tintOpacity = 0.10; g.corner = 34; g.border = 0.9
            g.blur = 0.85; g.highlight = 0.8; g.glow = 0.6
        }
        return g
    }
}

/// Blurs whatever is drawn below it inside the same window (the wallpaper video).
struct EffectBlur: NSViewRepresentable {
    var dark: Bool
    var strength: Double

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .withinWindow
        v.state = .active          // the wallpaper window is never key, so force it on
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = dark ? .hudWindow : .popover
        v.appearance = NSAppearance(named: dark ? .vibrantDark : .aqua)
        v.alphaValue = CGFloat(max(0, min(1, strength)))      // fades between sharp and fully blurred
    }
}

struct GlassBackground: View {
    let cfg: GlassConfig

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(cfg.corner), style: .continuous)
        ZStack {
            EffectBlur(dark: cfg.style == .frosted, strength: cfg.blur).clipShape(shape)
            shape.fill(Color(hex: cfg.tint).opacity(cfg.tintOpacity))
            if cfg.style == .liquid {
                // lit glass: a soft sheen, light gathering along the inner edge, and a bright rim that is
                // strongest at the top-left and bottom-right like a bevelled, refracting edge
                shape.fill(LinearGradient(gradient: Gradient(colors: [Color.white.opacity(0.26), Color.white.opacity(0.02)]),
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.stroke(Color.white.opacity(0.45 * cfg.glow), lineWidth: 12)
                    .blur(radius: 9)
                    .clipShape(shape)
                shape.strokeBorder(LinearGradient(gradient: Gradient(colors: [Color.white.opacity(0.95 * cfg.highlight),
                                                                             Color.white.opacity(0.06),
                                                                             Color.white.opacity(0.5 * cfg.highlight)]),
                                                  startPoint: .topLeading, endPoint: .bottomTrailing),
                                   lineWidth: 0.8 + 1.4 * CGFloat(cfg.border))
            } else {
                let edge = cfg.style == .frosted ? 0.18 : 0.55
                shape.strokeBorder(Color.white.opacity(edge * cfg.border), lineWidth: 1)
            }
        }
    }
}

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
            }.pickerStyle(SegmentedPickerStyle())

            if cfg.isOn {
                slider("Blur", bind(\.blur), 0...1)
                HStack {
                    ColorPicker("Tint", selection: Binding(get: { Color(hex: cfg.tint) },
                                                           set: { v in var c = cfg; c.tint = v.hex; glass = c }))
                }
                slider("Tint amount", bind(\.tintOpacity), 0...0.8)
                slider("Corners", bind(\.corner), 0...70)
                slider("Edge", bind(\.border), 0...1)
                slider("Padding", bind(\.padding), 0...80)
                if cfg.style == .liquid {
                    slider("Highlight", bind(\.highlight), 0...1)
                    slider("Edge glow", bind(\.glow), 0...1)
                }
                Button("Reset to \(cfg.style.title) preset") { setStyle(cfg.style) }
            }
        }
    }

    private func slider(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        HStack { Text(label).frame(width: 90, alignment: .leading); Slider(value: v, in: r) }
    }
}
