// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit
import AVFoundation
import CoreImage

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
    var glow = 0.5            // liquid: soft light halo around the letters
    var panel = false         // also draw a glass box behind (off by default: the glass is on the letters)

    var isOn: Bool { style != .off }

    enum CodingKeys: String, CodingKey { case style, blur, tint, tintOpacity, corner, border, padding, highlight, glow, panel }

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
        g.panel = (try? c.decode(Bool.self, forKey: .panel)) ?? g.panel
        self = g
    }

    static func preset(_ s: GlassStyle) -> GlassConfig {
        var g = GlassConfig()
        g.style = s
        switch s {
        case .off:
            break
        case .frosted:
            g.tint = "#D8E4F0"; g.tintOpacity = 0.28; g.corner = 24; g.border = 0.6
        case .bright:
            g.tint = "#FFFFFF"; g.tintOpacity = 0.45; g.corner = 26; g.border = 0.8
        case .liquid:
            g.tint = "#FFFFFF"; g.tintOpacity = 0.14; g.corner = 34; g.border = 0.9
            g.blur = 0.85; g.highlight = 0.9; g.glow = 0.6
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

/// Glass that fills the letters / symbols themselves: the blurred wallpaper is masked by the text shape,
/// with a light rim on the upper-left edges and a dark rim on the lower-right edges (a bevel).
struct GlassGlyphs: View {
    let cfg: GlassConfig
    let text: String
    let font: Font
    var edgeWidth: CGFloat = 1
    var backdrop: BackdropModel? = nil

    private func label() -> Text { Text(text).font(font) }

    /// Only the part of the text that is not covered by a copy of itself shifted by (dx, dy): a thin edge.
    private func rim(_ color: Color, dx: CGFloat, dy: CGFloat) -> some View {
        label().foregroundColor(color)
            .mask(ZStack {
                Rectangle()
                label().offset(x: dx, y: dy).blendMode(.destinationOut)
            }.compositingGroup())
    }

    var body: some View {
        let dark = cfg.style == .frosted
        let liquid = cfg.style == .liquid
        ZStack {
            if liquid && cfg.glow > 0 {
                label().foregroundColor(Color.white.opacity(0.4 * cfg.glow)).blur(radius: 5)
            }
            ZStack {
                GlassBlur(dark: dark, blur: cfg.blur, backdrop: backdrop)
                Color(hex: cfg.tint).opacity(cfg.tintOpacity)
                if liquid {
                    LinearGradient(gradient: Gradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.08)]),
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .mask(label())
            rim(Color.white.opacity(min(1, (dark ? 0.5 : 0.95) * cfg.highlight * (0.4 + cfg.border))),
                dx: edgeWidth, dy: edgeWidth)
            rim(Color.black.opacity(0.32 * cfg.border), dx: -edgeWidth, dy: -edgeWidth)
        }
    }
}

/// Optional glass box (only when "Also show a glass panel" is on).
struct GlassBackground: View {
    let cfg: GlassConfig
    var backdrop: BackdropModel? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(cfg.corner), style: .continuous)
        ZStack {
            GlassBlur(dark: cfg.style == .frosted, blur: cfg.blur, backdrop: backdrop).clipShape(shape)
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
                Text("The glass fills the letters and symbols.").font(.caption).foregroundColor(.secondary)
                slider("Blur", bind(\.blur), 0...1)
                HStack {
                    ColorPicker("Tint", selection: Binding(get: { Color(hex: cfg.tint) },
                                                           set: { v in var c = cfg; c.tint = v.hex; glass = c }))
                }
                slider("Tint amount", bind(\.tintOpacity), 0...0.9)
                slider("Highlight", bind(\.highlight), 0...1)
                slider("Edge", bind(\.border), 0...1)
                if cfg.style == .liquid {
                    slider("Glow", bind(\.glow), 0...1)
                }
                Toggle("Also show a glass panel behind", isOn: bind(\.panel))
                if cfg.panel {
                    slider("Corners", bind(\.corner), 0...70)
                    slider("Padding", bind(\.padding), 0...80)
                }
                Button("Reset to \(cfg.style.title) preset") { setStyle(cfg.style) }
            }
        }
    }

    private func slider(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        HStack { Text(label).frame(width: 90, alignment: .leading); Slider(value: v, in: r) }
    }
}

/// Makes a small blurred picture of the wallpaper frame that is on screen right now, cropped like the wallpaper
/// is (aspect-fill). Mods paint their text with it so their glass text really shows the blurred wallpaper.
final class BackdropRenderer {
    static let shared = BackdropRenderer()
    private let queue = DispatchQueue(label: "backdrop", qos: .utility)
    private var gens: [URL: AVAssetImageGenerator] = [:]
    private let ci = CIContext()

    /// Data-URI JPEG for mods (glass text inside a web view).
    func render(url: URL, secs: Double, screen: CGSize, blur: Double, done: @escaping (String?) -> Void) {
        queue.async { [weak self] in
            var result: String?
            if let self = self, let base = self.baseImage(url: url, secs: secs, screen: screen),
               let out = self.blurred(base, blur: blur),
               let data = NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) {
                result = "data:image/jpeg;base64," + data.base64EncodedString()
            }
            DispatchQueue.main.async { done(result) }
        }
    }

    /// Blurred wallpaper snapshots for the native glass widgets, one image per requested blur level (0...4).
    func renderImages(url: URL, secs: Double, screen: CGSize, levels: Set<Int>, done: @escaping ([Int: CGImage]) -> Void) {
        queue.async { [weak self] in
            var out: [Int: CGImage] = [:]
            if let self = self, let base = self.baseImage(url: url, secs: secs, screen: screen) {
                for l in levels { if let img = self.blurred(base, blur: Double(l) / 4) { out[l] = img } }
            }
            DispatchQueue.main.async { done(out) }
        }
    }

    /// A small (<= 480 px) frame of the video, cropped to the screen's aspect ratio.
    private func baseImage(url: URL, secs: Double, screen: CGSize) -> CIImage? {
        guard screen.width > 0, screen.height > 0 else { return nil }
        let gen: AVAssetImageGenerator
        if let g = gens[url] { gen = g } else {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 480, height: 480)
            g.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
            g.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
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
        if w / h > ar { let nw = h * ar; crop = CGRect(x: (w - nw) / 2, y: 0, width: nw, height: h) }
        else { let nh = w / ar; crop = CGRect(x: 0, y: (h - nh) / 2, width: w, height: nh) }
        return img.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
    }

    private func blurred(_ img: CIImage, blur: Double) -> CGImage? {
        let b = img.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5 + 9.0 * blur])
            .cropped(to: img.extent)
        return ci.createCGImage(b, from: b.extent)
    }
}
