// Dynawall · by Neoblizz7x
// Native macOS frosted-glass UI (Sonoma 14 → latest).
// All on-screen glass uses NSVisualEffectView / system materials.
// WindowServer owns downsample + blur + vibrancy + caching.
// Custom CIGaussian / snapshot path is retained only for web mods.

import SwiftUI
import AppKit
import AVFoundation
import CoreImage

enum GlassStyle: String, Codable, CaseIterable, Identifiable {
    case off, frosted, bright, liquid
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off:     return "Off"
        case .frosted: return "Frosted"
        case .bright:  return "Bright frosted"
        case .liquid:  return "Liquid"
        }
    }
}

/// One glass look. Used by the built-in widgets and by mods
/// (a mod instance gets a native glass panel behind it because a web view
/// cannot sample the wallpaper that lies outside of it).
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

    var isOn: Bool { style != .off }

    enum CodingKeys: String, CodingKey {
        case style, blur, tint, tintOpacity, corner, border, padding, highlight, glow, panel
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
    var backdrop: BackdropModel? = nil   // ignored – native path only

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
        let dark   = cfg.style == .frosted
        let liquid = cfg.style == .liquid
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

// MARK: - Panel glass (optional rounded glass box behind content)

/// Optional glass box (only when “Also show a glass panel” is on).
struct GlassBackground: View {
    let cfg: GlassConfig
    var backdrop: BackdropModel? = nil   // ignored – native path only

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(cfg.corner), style: .continuous)
        ZStack {
            // Native system material, clipped to the continuous rounded rect
            GlassBlur(dark: cfg.style == .frosted, blur: cfg.blur, style: cfg.style)
                .clipShape(shape)

            // Tint overlay
            shape.fill(Color(hex: cfg.tint).opacity(cfg.tintOpacity))

            if cfg.style == .liquid {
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
                Text("Uses macOS system materials (NSVisualEffectView). WindowServer performs the blur.")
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
                if cfg.style == .liquid {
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

// MARK: - Backdrop renderer (web-mods only)

/// Makes a small blurred picture of the current wallpaper frame for web mods.
/// Native widgets no longer use this path.
final class BackdropRenderer {
    static let shared = BackdropRenderer()
    private let queue = DispatchQueue(label: "backdrop", qos: .utility)
    private var gens: [URL: AVAssetImageGenerator] = [:]
    private let ci = CIContext()

    /// Data-URI JPEG for mods (glass text inside a web view).
    func render(url: URL, secs: Double, screen: CGSize, blur: Double, done: @escaping (String?) -> Void) {
        queue.async { [weak self] in
            var result: String?
            if let self = self,
               let base = self.baseImage(url: url, secs: secs, screen: screen),
               let out  = self.blurred(base, blur: blur),
               let data = NSBitmapImageRep(cgImage: out)
                            .representation(using: .jpeg, properties: [.compressionFactor: 0.6]) {
                result = "data:image/jpeg;base64," + data.base64EncodedString()
            }
            DispatchQueue.main.async { done(result) }
        }
    }

    /// Blurred wallpaper snapshots for any remaining consumers, one image per requested blur level (0…4).
    func renderImages(url: URL, secs: Double, screen: CGSize, levels: Set<Int>, done: @escaping ([Int: CGImage]) -> Void) {
        queue.async { [weak self] in
            var out: [Int: CGImage] = [:]
            if let self = self, let base = self.baseImage(url: url, secs: secs, screen: screen) {
                for l in levels {
                    if let img = self.blurred(base, blur: Double(l) / 4) { out[l] = img }
                }
            }
            DispatchQueue.main.async { done(out) }
        }
    }

    /// A small (≤ 480 px) frame of the video, cropped to the screen’s aspect ratio.
    private func baseImage(url: URL, secs: Double, screen: CGSize) -> CIImage? {
        guard screen.width > 0, screen.height > 0 else { return nil }
        let gen: AVAssetImageGenerator
        if let g = gens[url] {
            gen = g
        } else {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 480, height: 480)
            g.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
            g.requestedTimeToleranceAfter  = CMTime(seconds: 0.2, preferredTimescale: 600)
            gens = [url: g]
            gen = g
        }
        let dur = gen.asset.duration.seconds
        let t = dur.isFinite && dur > 0 ? min(secs, max(0, dur - 0.05)) : secs
        guard let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) else { return nil }
        let img = CIImage(cgImage: cg)
        let ar = screen.width / screen.height
        let w = img.extent.width, h = img.extent.height
        var crop = img.extent
        if w / h > ar {
            let nw = h * ar
            crop = CGRect(x: (w - nw) / 2, y: 0, width: nw, height: h)
        } else {
            let nh = w / ar
            crop = CGRect(x: 0, y: (h - nh) / 2, width: w, height: nh)
        }
        return img.cropped(to: crop)
                   .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
    }

    private func blurred(_ img: CIImage, blur: Double) -> CGImage? {
        let b = img.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5 + 9.0 * blur])
            .cropped(to: img.extent)
        return ci.createCGImage(b, from: b.extent)
    }
}


