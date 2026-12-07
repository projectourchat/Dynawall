// Dynawall · by Neoblizz7x
// Scene mods (.dymod with "kind": "scene"): the mod's JSON scene / JavaScript produces a tree of nodes,
// and this file draws that tree with native SwiftUI + Canvas. No Swift compiling, no web view.
//
// Node types: stack (dir h|v|z) · text · image · shape · bars · progress · canvas · spacer
// Every node also accepts the common style keys (w, h, pad, bg, radius, glass, glow, opacity, rotate, scale, x, y, blur, shadow…).
// The full reference is docs/MOD_SDK.md.

import SwiftUI
import AppKit

// MARK: - Console (what mods print and what goes wrong)

final class ModConsole: ObservableObject {
    static let shared = ModConsole()

    struct Entry: Identifiable {
        let id = UUID()
        let date = Date()
        let modID: String
        let level: String      // "info" | "warn" | "error"
        let text: String
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var errorCount: [String: Int] = [:]

    func log(_ modID: String, _ level: String, _ text: String) {
        let add = { [weak self] in
            guard let self = self else { return }
            self.entries.append(Entry(modID: modID, level: level, text: text))
            if self.entries.count > 400 { self.entries.removeFirst(self.entries.count - 400) }
            if level == "error" { self.errorCount[modID, default: 0] += 1 }
        }
        if Thread.isMainThread { add() } else { DispatchQueue.main.async(execute: add) }
    }

    func clear() {
        entries.removeAll()
        errorCount.removeAll()
    }
}

// MARK: - Colours

extension Color {
    /// "#RGB", "#RRGGBB", "#RRGGBBAA" or a few names (white, black, clear, red…). Anything else is clear.
    init(dyHex raw: String) {
        var s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        switch s {
        case "white": self = .white; return
        case "black": self = .black; return
        case "clear", "transparent", "none": self = .clear; return
        case "red": self = .red; return
        case "green": self = .green; return
        case "blue": self = .blue; return
        case "yellow": self = .yellow; return
        case "orange": self = .orange; return
        case "pink": self = .pink; return
        case "purple": self = .purple; return
        case "gray", "grey": self = .gray; return
        default: break
        }
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        var v: UInt64 = 0
        guard (s.count == 6 || s.count == 8), Scanner(string: s).scanHexInt64(&v) else { self = .clear; return }
        let r, g, b, a: Double
        if s.count == 8 {
            r = Double((v >> 24) & 255) / 255; g = Double((v >> 16) & 255) / 255
            b = Double((v >> 8) & 255) / 255;  a = Double(v & 255) / 255
        } else {
            r = Double((v >> 16) & 255) / 255; g = Double((v >> 8) & 255) / 255
            b = Double(v & 255) / 255;         a = 1
        }
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

// MARK: - Scene node

/// One node of the tree a mod returns. Built leniently from JSON: a wrong type on one key never breaks the whole scene.
/// Each glass node is a real system backdrop view, so a mod gets a limited number of them (the rest draw plain).
final class SceneGlassBudget {
    var left = 12
    /// Each glowing node is a Metal layer plus a GPU pipeline run, so a mod gets only a few (the rest draw plain).
    var glowLeft = 4
}

struct SceneNode {
    let type: String
    let p: [String: Any]
    let children: [SceneNode]

    static func parse(_ json: String) -> SceneNode? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return SceneNode(obj, depth: 0, budget: SceneGlassBudget())
    }

    init(_ o: [String: Any], depth: Int, budget: SceneGlassBudget) {
        type = (o["type"] as? String) ?? "stack"
        var props = o
        props["children"] = nil
        for key in ["glass", "glassText"] where props[key] != nil {
            if let b = props[key] as? Bool, !b { continue }
            if budget.left > 0 { budget.left -= 1 } else { props[key] = nil }
        }
        if let v = props["glow"] {
            if let b = v as? Bool, !b { /* explicit off: costs nothing */ }
            else if budget.glowLeft > 0 { budget.glowLeft -= 1 }
            else { props["glow"] = nil }
        }
        p = props
        if depth < 24, let kids = o["children"] as? [[String: Any]] {
            children = kids.prefix(500).map { SceneNode($0, depth: depth + 1, budget: budget) }
        } else {
            children = []
        }
    }

    init(type: String, p: [String: Any], children: [SceneNode]) {
        self.type = type
        self.p = p
        self.children = children
    }

    /// The mod-wide glow (manifest default / the user's setting in Settings > Mods) is applied by giving the root node
    /// `glow: true` (= follow that look). A root that sets its own `glow` (even `false`) is left alone.
    func applyingInstanceGlow(_ g: ModGlow?) -> SceneNode {
        guard let g = g, g.isOn, p["glow"] == nil else { return self }
        var np = p
        np["glow"] = true
        return SceneNode(type: type, p: np, children: children)
    }

    /// Changes whenever anything that is drawn for this node (or below it) changes. Only used by glowing nodes,
    /// to know when the glow has to be recomputed.
    var glowSignature: String {
        func tree(_ n: SceneNode) -> [String: Any] {
            var o = n.p
            if !n.children.isEmpty { o["children"] = n.children.map { tree($0) } }
            return o
        }
        guard let d = try? JSONSerialization.data(withJSONObject: tree(self), options: [.sortedKeys]) else {
            return UUID().uuidString   // not serialisable: recompute every time (still throttled)
        }
        return String(d.hashValue)
    }

    func num(_ k: String) -> CGFloat? {
        if let n = p[k] as? Double, n.isFinite { return CGFloat(n) }
        return nil
    }
    func str(_ k: String) -> String? { p[k] as? String }
    func bool(_ k: String) -> Bool { (p[k] as? Bool) ?? false }
    func nums(_ k: String) -> [Double] {
        guard let a = p[k] as? [Any] else { return [] }
        return a.prefix(512).compactMap { ($0 as? Double).flatMap { $0.isFinite ? $0 : nil } }
    }
    func strings(_ k: String) -> [String] {
        guard let a = p[k] as? [Any] else { return [] }
        return a.prefix(16).compactMap { $0 as? String }
    }
}

/// What the renderer needs to know about the mod instance it draws for.
struct SceneEnv {
    var glass: GlassConfig?
    var dir: URL
    var stamp: Double
    /// The glow look of this mod instance (user setting, else manifest default). `"glow": true` on a node follows it.
    var glow: ModGlow? = nil
    var glassRendererPreference: GlassRendererPreference = .inherit
    /// true while a node is rasterised as the source of a glow: no glass (AppKit views cannot be captured) and no glow.
    var capturing = false

    var forCapture: SceneEnv { var e = self; e.capturing = true; return e }
}

// MARK: - Images

enum SceneImageCache {
    private static let cache = NSCache<NSString, NSImage>()

    /// "@artwork…" is the cover of whatever is playing; anything else is a file inside the mod's own folder.
    static func image(src: String, env: SceneEnv) -> NSImage? {
        if src.hasPrefix("@artwork") {
            let np = NowPlayingMonitor.shared
            guard let a = np.artwork, a.id == np.media?.trackID else { return nil }
            return ArtworkImageCache.image(for: a)
        }
        // "@app:<bundle id>" is the icon of an app (dy.apps.get(...).icon). Only the picture; facts about apps need "apps".
        if src.hasPrefix("@app:") { return AppMonitor.shared.icon(for: String(src.dropFirst(5))) }
        guard !src.isEmpty, !src.hasPrefix("/"), !src.contains("..") else { return nil }
        let base = env.dir.resolvingSymlinksInPath()
        let file = base.appendingPathComponent(src).standardizedFileURL
        guard file.path.hasPrefix(base.standardizedFileURL.path) else { return nil }
        let key = "\(file.path)#\(env.stamp)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let img = NSImage(contentsOf: file) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
}

// MARK: - Glass (Universal Glass Engine: system NSVisualEffectView or Liquid Metal)

/// Resolves a node's `glass` property.
/// - `true`: follow the mod instance / user glass setting (off → no glass).
/// - style name: frosted | bright | liquid | crystal | water | prismatic | smoked | iridescent.
/// - object: GlassConfig fields, or API 5 material `{ type, preset, optics, surface, lighting }`.
func sceneGlass(_ value: Any?, env: SceneEnv, corner: Double = 0) -> GlassConfig? {
    if env.capturing || !SettingsStore.shared.glass.enabled || SettingsStore.shared.glass.renderer == .none || env.glassRendererPreference == .none { return nil }
    var g: GlassConfig?
    if let name = value as? String, let style = GlassStyle(rawValue: name), style != .off {
        g = GlassConfig.preset(style)
    } else if let on = value as? Bool {
        if on, let e = env.glass, e.isOn { g = e }
    } else if let dict = value as? [String: Any] {
        if let fromMat = glassConfig(fromMaterialDict: dict) {
            g = fromMat
        } else if let styleName = dict["style"] as? String, let st = GlassStyle(rawValue: styleName) {
            var c = GlassConfig.preset(st)
            if let v = dict["blur"] as? Double { c.blur = v }
            if let v = dict["tint"] as? String { c.tint = v }
            if let v = dict["tintOpacity"] as? Double { c.tintOpacity = v }
            if let v = dict["corner"] as? Double { c.corner = v }
            if let v = dict["border"] as? Double { c.border = v }
            if let v = dict["highlight"] as? Double { c.highlight = v }
            if let v = dict["glow"] as? Double { c.glow = v }
            if let v = dict["panel"] as? Bool { c.panel = v }
            g = c.isOn ? c : nil
        }
    }
    guard var cfg = g, cfg.isOn else { return nil }
    if corner > 0 { cfg.corner = corner }
    return cfg
}

/// API 5 material container → GlassConfig (shared by system + liquid backends).
func glassConfig(fromMaterialDict dict: [String: Any]) -> GlassConfig? {
    let material = dict["material"] as? [String: Any]
    let root = material ?? dict
    let type = ((root["type"] as? String) ?? (dict["type"] as? String))?.lowercased()
    let presetName = (root["preset"] as? String) ?? (dict["preset"] as? String)
    let known = presetName.flatMap { GlassStyle(rawValue: $0) }
    guard type == "liquidglass" || type == "glass" || known != nil else { return nil }
    var g = GlassConfig.preset(known ?? .liquid)
    func number(_ object: [String: Any], _ key: String) -> Double? {
        guard let n = object[key] as? NSNumber else { return nil }
        let v = n.doubleValue
        return v.isFinite ? v : nil
    }
    func bounded(_ value: Double?, _ range: ClosedRange<Double>) -> Double? {
        value.map { min(range.upperBound, max(range.lowerBound, $0)) }
    }
    let optics = root["optics"] as? [String: Any] ?? [:]
    let surface = root["surface"] as? [String: Any] ?? [:]
    let lighting = root["lighting"] as? [String: Any] ?? [:]
    g.opticalIOR = bounded(number(optics, "ior"), 1.0...2.5)
    g.opticalThickness = bounded(number(optics, "thickness"), 0.0...2.0)
    g.opticalRefraction = bounded(number(optics, "refraction"), 0.0...1.0)
    g.opticalFresnel = bounded(number(optics, "fresnel"), 0.0...1.0)
    g.opticalDispersion = bounded(number(optics, "dispersion"), 0.0...1.0)
    g.opticalRoughness = bounded(number(surface, "roughness"), 0.0...1.0)
    let animation = root["animation"] as? [String: Any] ?? [:]
    let animationEnabled = animation["enabled"] as? Bool ?? true
    g.opticalFluidIntensity = animationEnabled
        ? bounded(number(animation, "fluidIntensity"), 0.0...1.0) : 0
    g.opticalFluidSpeed = bounded(number(animation, "fluidSpeed") ?? number(animation, "speed"), 0.0...4.0)
    if let caustics = lighting["caustics"] as? Bool {
        g.opticalCaustics = caustics ? 0.25 : 0
    } else {
        g.opticalCaustics = bounded(number(lighting, "caustics"), 0.0...1.0)
    }
    g.opticalEdgeLight = bounded(number(lighting, "edgeLight"), 0.0...1.0)
    if let radius = number(surface, "radius") { g.corner = min(100, max(0, radius)) }
    if let border = number(surface, "border") { g.border = min(1, max(0, border)) }
    if let tint = root["tint"] as? String { g.tint = tint }
    if let opacity = number(root, "tintOpacity") { g.tintOpacity = min(1, max(0, opacity)) }
    return g.isOn ? g : nil
}

// MARK: - Glow (Deep Glow, see DeepGlow.swift)

/// What `glow` means on a node. `true` follows the look the user / manifest chose for the mod (off there = off here);
/// a preset name or an object is the author's own look. Nothing when glow is off in Settings > Performance.
func sceneGlowConfig(_ node: SceneNode, env: SceneEnv) -> ModGlow? {
    guard !env.capturing, let v = node.p["glow"],
          SettingsStore.shared.perf.glowQuality != "off",
          DeepGlowEngine.shared != nil else { return nil }
    let g: ModGlow?
    if let name = v as? String {
        g = ModGlow.preset(name) ?? ModGlow.soft
    } else if let d = v as? [String: Any] {
        g = ModGlow(dict: d)
    } else if let b = v as? Bool {
        if !b { return nil }
        if let e = env.glow { g = e.isOn ? e : nil } else { g = ModGlow.soft }
    } else {
        g = nil
    }
    guard let out = g, out.isOn else { return nil }
    return out
}

// MARK: - Renderer

struct SceneNodeView: View {
    let node: SceneNode
    let env: SceneEnv

    var body: some View {
        SceneNodeContent(node: node, env: env).modifier(SceneStyle(node: node, env: env))
    }
}

/// The node itself, without the common style keys.
struct SceneNodeContent: View {
    let node: SceneNode
    let env: SceneEnv

    var body: some View { content }

    @ViewBuilder private var content: some View {
        switch node.type {
        case "text": SceneText(node: node, env: env)
        case "image": SceneImage(node: node, env: env)
        case "shape": SceneShape(node: node)
        case "bars": SceneBars(node: node)
        case "progress": SceneProgress(node: node)
        case "canvas": SceneCanvas(node: node)
        case "graph": SceneGraph(node: node)
        case "gauge": SceneGauge(node: node)
        case "spacer": Spacer(minLength: 0)
        default: SceneStack(node: node, env: env)
        }
    }
}

private func sceneHAlign(_ s: String?) -> HorizontalAlignment {
    switch s {
    case "start", "leading": return .leading
    case "end", "trailing": return .trailing
    default: return .center
    }
}
private func sceneVAlign(_ s: String?) -> VerticalAlignment {
    switch s {
    case "start", "top": return .top
    case "end", "bottom": return .bottom
    default: return .center
    }
}
private func sceneZAlign(_ s: String?) -> Alignment {
    switch s {
    case "top": return .top
    case "bottom": return .bottom
    case "leading", "start": return .leading
    case "trailing", "end": return .trailing
    case "topLeading": return .topLeading
    case "topTrailing": return .topTrailing
    case "bottomLeading": return .bottomLeading
    case "bottomTrailing": return .bottomTrailing
    default: return .center
    }
}

struct SceneStack: View {
    let node: SceneNode
    let env: SceneEnv

    private var dir: String {
        switch node.type {
        case "hstack": return "h"
        case "vstack": return "v"
        case "zstack": return "z"
        default: return node.str("dir") ?? "v"
        }
    }

    var body: some View {
        let spacing = node.num("spacing") ?? 8
        let kids = ForEach(Array(node.children.enumerated()), id: \.offset) { _, c in
            SceneNodeView(node: c, env: env)
        }
        switch dir {
        case "h":
            HStack(alignment: sceneVAlign(node.str("align")), spacing: spacing) { kids }
        case "z":
            ZStack(alignment: sceneZAlign(node.str("align"))) { kids }
        default:
            VStack(alignment: sceneHAlign(node.str("align")), spacing: spacing) { kids }
        }
    }
}

// MARK: Text

private func sceneWeight(_ s: String?) -> Font.Weight {
    switch s {
    case "ultralight": return .ultraLight
    case "thin": return .thin
    case "light": return .light
    case "medium": return .medium
    case "semibold": return .semibold
    case "bold": return .bold
    case "heavy": return .heavy
    case "black": return .black
    default: return .regular
    }
}

private func sceneFont(_ n: SceneNode) -> Font {
    let size = n.num("size") ?? 16
    let weight = sceneWeight(n.str("weight"))
    var f: Font
    if let fam = n.str("font"), !fam.isEmpty {
        f = Font.custom(fam, size: size)
        if weight != .regular { f = f.weight(weight) }
    } else {
        let design: Font.Design
        switch n.str("design") {
        case "rounded": design = .rounded
        case "serif": design = .serif
        case "mono": design = .monospaced
        default: design = .default
        }
        f = Font.system(size: size, weight: weight, design: design)
    }
    if n.bool("digits") { f = f.monospacedDigit() }
    return f
}

struct SceneText: View {
    let node: SceneNode
    let env: SceneEnv
    @ObservedObject private var settingsStore = SettingsStore.shared

    var body: some View {
        let align: TextAlignment = node.str("textAlign") == "leading" ? .leading
            : node.str("textAlign") == "trailing" ? .trailing : .center
        if let g = sceneGlass(node.p["glassText"], env: env) {
            // letters filled with system frosted glass; `color` is ignored, the glass is the fill
            GlassGlyphs(cfg: g, text: node.str("text") ?? "", font: sceneFont(node), preference: env.glassRendererPreference)
                .multilineTextAlignment(align)
                .lineLimit(node.num("lines").map { Int($0) })
        } else {
            Text(verbatim: node.str("text") ?? "")
                .font(sceneFont(node))
                .tracking(node.num("tracking") ?? 0)
                .foregroundColor(Color(dyHex: node.str("color") ?? "#FFFFFF"))
                .multilineTextAlignment(align)
                .lineLimit(node.num("lines").map { Int($0) })
                .minimumScaleFactor(node.num("minScale") ?? 1)
        }
    }
}

// MARK: Image

struct SceneImage: View {
    let node: SceneNode
    let env: SceneEnv

    var body: some View {
        let mode: ContentMode = node.str("fit") == "fit" ? .fit : .fill
        Color.clear.overlay(
            Group {
                if let img = SceneImageCache.image(src: node.str("src") ?? "", env: env) {
                    if let tint = node.str("tint") {
                        Image(nsImage: img).resizable().renderingMode(.template)
                            .aspectRatio(contentMode: mode).foregroundColor(Color(dyHex: tint))
                    } else {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: mode)
                    }
                } else if let ph = node.str("placeholder") {
                    Color(dyHex: ph)
                } else {
                    Color.clear
                }
            }
        )
        .clipped()
    }
}

// MARK: Shape

struct SceneShape: View {
    let node: SceneNode

    private var fillStyle: AnyShapeStyle {
        let g = node.strings("gradient")
        if g.count >= 2 {
            let a = Double(node.num("angle") ?? 90) * .pi / 180
            let dx = CGFloat(cos(a) / 2), dy = CGFloat(sin(a) / 2)
            return AnyShapeStyle(LinearGradient(colors: g.map { Color(dyHex: $0) },
                                                startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                                                endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)))
        }
        return AnyShapeStyle(Color(dyHex: node.str("fill") ?? "#FFFFFF"))
    }

    private func drawn<S: Shape>(_ s: S) -> some View {
        s.fill(fillStyle)
            .overlay(s.stroke(Color(dyHex: node.str("stroke") ?? "clear"), lineWidth: node.num("lineWidth") ?? 0))
    }

    var body: some View {
        switch node.str("shape") ?? "rect" {
        case "circle": drawn(Circle())
        case "ellipse": drawn(Ellipse())
        case "capsule": drawn(Capsule())
        default: drawn(RoundedRectangle(cornerRadius: node.num("radius") ?? 0, style: .continuous))
        }
    }
}

// MARK: Bars (audio visualizer)

struct SceneBars: View {
    let node: SceneNode

    var body: some View {
        let vals = node.nums("values")
        let color = Color(dyHex: node.str("color") ?? "#FFFFFF")
        let gap = node.num("gap") ?? 3
        let radius = node.num("radius") ?? 2
        let minH = node.num("minHeight") ?? 2
        let center = node.str("mode") == "center"
        Canvas { ctx, size in
            let n = vals.count
            guard n > 0, size.width > 0, size.height > 0 else { return }
            let bw = max(1, (size.width - gap * CGFloat(n - 1)) / CGFloat(n))
            for i in 0..<n {
                let v = CGFloat(min(1, max(0, vals[i])))
                let h = min(size.height, max(minH, v * size.height))
                let x = CGFloat(i) * (bw + gap)
                let y = center ? (size.height - h) / 2 : size.height - h
                let rect = CGRect(x: x, y: y, width: bw, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(radius, bw / 2)), with: .color(color))
            }
        }
    }
}

// MARK: Progress (straight or wave)

struct SceneProgress: View {
    let node: SceneNode

    var body: some View {
        let value = CGFloat(min(1, max(0, node.num("value") ?? 0)))
        let color = Color(dyHex: node.str("color") ?? "#FFFFFF")
        let track = Color(dyHex: node.str("track") ?? "#FFFFFF33")
        let thickness = node.num("thickness") ?? 4
        let wave = node.str("style") == "wave"
        let amp = node.num("amplitude") ?? 4
        let len = node.num("wavelength") ?? 24
        let phase = node.num("phase") ?? 0
        Canvas { ctx, size in
            guard size.width > 0, size.height > 0 else { return }
            let midY = size.height / 2
            let endX = size.width * value
            let style = StrokeStyle(lineWidth: thickness, lineCap: .round)
            var base = Path()
            base.move(to: CGPoint(x: thickness / 2, y: midY))
            base.addLine(to: CGPoint(x: size.width - thickness / 2, y: midY))
            ctx.stroke(base, with: .color(track), style: style)
            guard endX > 0 else { return }
            var done = Path()
            if wave {
                var x: CGFloat = 0
                done.move(to: CGPoint(x: 0, y: midY + sin(phase) * amp))
                while x <= endX {
                    done.addLine(to: CGPoint(x: x, y: midY + sin(x / len * 2 * .pi + phase) * amp))
                    x += 2
                }
            } else {
                done.move(to: CGPoint(x: thickness / 2, y: midY))
                done.addLine(to: CGPoint(x: max(thickness / 2, endX), y: midY))
            }
            ctx.stroke(done, with: .color(color), style: style)
        }
    }
}

// MARK: Canvas (free drawing from a list of ops)

struct SceneCanvas: View {
    let node: SceneNode

    var body: some View {
        let ops = (node.p["ops"] as? [[String: Any]]) ?? []
        let norm = node.str("unit") == "norm"
        Canvas { ctx, size in
            for o in ops.prefix(4000) { SceneCanvas.draw(o, ctx, size, norm) }
        }
    }

    private static func n(_ o: [String: Any], _ k: String, _ d: CGFloat = 0) -> CGFloat {
        if let v = o[k] as? Double, v.isFinite { return CGFloat(v) }
        return d
    }

    private static func draw(_ o: [String: Any], _ ctx: GraphicsContext, _ size: CGSize, _ norm: Bool) {
        let sx: CGFloat = norm ? size.width : 1
        let sy: CGFloat = norm ? size.height : 1
        let fill = (o["fill"] as? String).map { Color(dyHex: $0) }
        let stroke = (o["stroke"] as? String).map { Color(dyHex: $0) }
        let lw = n(o, "lw", 1)
        let alpha = Double(n(o, "a", 1))
        var c = ctx
        c.opacity = alpha
        switch o["op"] as? String ?? "" {
        case "rect":
            let r = CGRect(x: n(o, "x") * sx, y: n(o, "y") * sy, width: n(o, "w") * sx, height: n(o, "h") * sy)
            let path = Path(roundedRect: r, cornerRadius: n(o, "r"))
            if let f = fill { c.fill(path, with: .color(f)) }
            if let s = stroke { c.stroke(path, with: .color(s), lineWidth: lw) }
        case "circle":
            let rad = n(o, "r", 4) * (norm ? min(size.width, size.height) : 1)
            let r = CGRect(x: n(o, "x") * sx - rad, y: n(o, "y") * sy - rad, width: rad * 2, height: rad * 2)
            let path = Path(ellipseIn: r)
            if let f = fill { c.fill(path, with: .color(f)) }
            if let s = stroke { c.stroke(path, with: .color(s), lineWidth: lw) }
        case "line":
            var path = Path()
            path.move(to: CGPoint(x: n(o, "x1") * sx, y: n(o, "y1") * sy))
            path.addLine(to: CGPoint(x: n(o, "x2") * sx, y: n(o, "y2") * sy))
            c.stroke(path, with: .color(stroke ?? .white), style: StrokeStyle(lineWidth: lw, lineCap: .round))
        case "poly":
            guard let pts = o["points"] as? [[Double]], pts.count > 1 else { break }
            var path = Path()
            for (i, p) in pts.prefix(2000).enumerated() where p.count >= 2 && p[0].isFinite && p[1].isFinite {
                let pt = CGPoint(x: CGFloat(p[0]) * sx, y: CGFloat(p[1]) * sy)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            if (o["closed"] as? Bool) == true { path.closeSubpath() }
            if let f = fill { c.fill(path, with: .color(f)) }
            if let s = stroke { c.stroke(path, with: .color(s), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)) }
        case "text":
            let fs = n(o, "size", 14)
            let t = Text(verbatim: (o["text"] as? String) ?? "")
                .font(.system(size: fs, weight: sceneWeight(o["weight"] as? String)))
                .foregroundColor(Color(dyHex: (o["color"] as? String) ?? "#FFFFFF"))
            let anchor: UnitPoint = (o["align"] as? String) == "leading" ? .leading
                : (o["align"] as? String) == "trailing" ? .trailing : .center
            c.draw(t, at: CGPoint(x: n(o, "x") * sx, y: n(o, "y") * sy), anchor: anchor)
        default:
            break
        }
    }
}

// MARK: - Common style keys

struct SceneStyle: ViewModifier {
    let node: SceneNode
    let env: SceneEnv

    /// Padding, size and background: what decides how big a node is and how its crisp picture looks. A glow captures
    /// exactly this (without opacity / rotation / offset / blur / shadow, which then apply to node and glow together).
    static func layout<C: View>(_ content: C, node: SceneNode, env: SceneEnv) -> some View {
        let pad = node.num("pad") ?? 0
        return content
            .padding(.horizontal, node.num("padX") ?? pad)
            .padding(.vertical, node.num("padY") ?? pad)
            .frame(width: node.num("w"), height: node.num("h"))
            .frame(maxWidth: node.bool("fillW") ? CGFloat.infinity : nil,
                   maxHeight: node.bool("fillH") ? CGFloat.infinity : nil)
            .background(SceneStyleBackground(node: node, env: env, radius: node.num("radius") ?? 0))
    }

    func body(content: Content) -> some View {
        SceneStyle.layout(content, node: node, env: env)
            .overlay(glowOverlay)
            .opacity(Double(node.num("opacity") ?? 1))
            .scaleEffect(node.num("scale") ?? 1)
            .rotationEffect(.degrees(Double(node.num("rotate") ?? 0)))
            .blur(radius: min(24, node.num("blur") ?? 0))   // softening only; glass must use `glass` / `glassText`
            .offset(x: node.num("x") ?? 0, y: node.num("y") ?? 0)
            .modifier(SceneShadow(color: node.str("shadow"), radius: node.num("shadowBlur") ?? 8))
    }

    @ViewBuilder private var glowOverlay: some View {
        if let g = sceneGlowConfig(node, env: env) {
            let cap = env.forCapture
            let art = NowPlayingMonitor.shared.artwork?.id ?? ""
            GlowOverlay(
                glow: g,
                signature: "\(node.glowSignature)|\(env.stamp)|\(art)",
                source: { AnyView(SceneStyle.layout(SceneNodeContent(node: node, env: cap), node: node, env: cap)) })
        }
    }
}

/// A node's glass panel (the user's / author's glass look) or its plain `bg` colour.
/// API 5: also accepts `material` / `type: "material"` containers via sceneGlass.
struct SceneStyleBackground: View {
    let node: SceneNode
    let env: SceneEnv
    let radius: CGFloat
    @ObservedObject private var settingsStore = SettingsStore.shared

    var body: some View {
        // Prefer explicit glass; else material envelope on this node.
        let glassValue: Any? = node.p["glass"]
            ?? node.p["material"]
            ?? (node.type == "material" ? node.p : nil)
        if let g = sceneGlass(glassValue, env: env, corner: Double(radius)) {
            // Unified path: Liquid when global/mod prefers it and engine is ready.
            UnifiedGlassBackground(material: g, preference: env.glassRendererPreference)
        } else if let c = node.str("bg") {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color(dyHex: c))
        }
    }
}

private struct SceneShadow: ViewModifier {
    let color: String?
    let radius: CGFloat
    func body(content: Content) -> some View {
        if let c = color {
            content.shadow(color: Color(dyHex: c), radius: radius)
        } else {
            content
        }
    }
}

// MARK: - The view a scripted mod instance is drawn with

struct ScriptedModView: View {
    let mod: InstalledMod
    let size: CGSize
    let options: [String: Any]
    let glass: GlassConfig?
    let glow: ModGlow?
    let glassRendererPreference: GlassRendererPreference
    @StateObject private var host: ScriptedModHost

    init(mod: InstalledMod, instanceID: UUID, size: CGSize, options: [String: Any], glass: GlassConfig?, glow: ModGlow? = nil, glassRendererPreference: GlassRendererPreference = .inherit) {
        self.mod = mod
        self.size = size
        self.options = options
        self.glass = glass
        self.glow = glow
        self.glassRendererPreference = glassRendererPreference
        _host = StateObject(wrappedValue: ScriptedModHost(mod: mod, instanceID: instanceID))
    }

    private var signature: String {
        let o = options.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ";")
        return "\(Int(size.width))x\(Int(size.height))|\(o)"
    }

    var body: some View {
        ZStack {
            if let root = host.root {
                SceneNodeView(node: root.applyingInstanceGlow(glow),
                              env: SceneEnv(glass: glass, dir: mod.dir, stamp: mod.stamp, glow: glow, glassRendererPreference: glassRendererPreference))
            } else if let failure = host.failure {
                Text(failure)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.red)
                    .padding(8)
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear { host.configure(size: size, options: options) }
        .onChange(of: signature) { _, _ in host.configure(size: size, options: options) }
    }
}


// MARK: Graph (realtime line / area / step / bars from a list of values)

/// `{ "type": "graph", "values": [...], "style": "line" | "area" | "step" | "bars", "color": "#44CCFF" }`
/// or several lines: `"series": [ { "values": [...], "color": "...", "style": "area" }, ... ]`.
/// `min` / `max` fix the value range (auto when missing), `phase` 0…1 slides the graph left between two samples so
/// it moves smoothly (feed it `dy.systemPhase` or `series.phase()`), `grid` = number of horizontal guide lines,
/// `smooth` rounds the corners, `dot` marks the newest value, `lineWidth`, `gridColor`, `fillOpacity`.
struct SceneGraph: View {
    let node: SceneNode

    private struct Trace {
        var values: [Double]
        var color: Color
        var style: String
        var width: CGFloat
    }

    private static func values(_ any: Any?) -> [Double] {
        guard let a = any as? [Any] else { return [] }
        var out: [Double] = []
        for item in a.suffix(1000) {
            if let d = item as? Double, d.isFinite { out.append(d) } else { out.append(0) }
        }
        return out
    }

    private func traces() -> [Trace] {
        let baseColor = node.str("color") ?? "#7AE7FF"
        let baseStyle = node.str("style") ?? "line"
        let baseWidth = node.num("lineWidth") ?? 2
        var out: [Trace] = []
        if let list = node.p["series"] as? [[String: Any]] {
            for o in list.prefix(8) {
                let v = SceneGraph.values(o["values"])
                if v.isEmpty { continue }
                let c = (o["color"] as? String) ?? baseColor
                let st = (o["style"] as? String) ?? baseStyle
                var w = baseWidth
                if let lw = o["lineWidth"] as? Double, lw.isFinite { w = CGFloat(lw) }
                out.append(Trace(values: v, color: Color(dyHex: c), style: st, width: w))
            }
        }
        let single = SceneGraph.values(node.p["values"])
        if !single.isEmpty {
            out.insert(Trace(values: single, color: Color(dyHex: baseColor), style: baseStyle, width: baseWidth), at: 0)
        }
        return out
    }

    private static func linePath(_ pts: [CGPoint], smooth: Bool, step: Bool) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
            return path
        }
        if step {
            for i in 1..<pts.count {
                path.addLine(to: CGPoint(x: pts[i].x, y: pts[i - 1].y))
                path.addLine(to: pts[i])
            }
            return path
        }
        if smooth && pts.count > 2 {
            let last = pts.count - 1
            for i in 0..<last {
                let p0 = pts[max(0, i - 1)]
                let p1 = pts[i]
                let p2 = pts[i + 1]
                let p3 = pts[min(last, i + 2)]
                let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
                let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
                path.addCurve(to: p2, control1: c1, control2: c2)
            }
            return path
        }
        for i in 1..<pts.count { path.addLine(to: pts[i]) }
        return path
    }

    var body: some View {
        let all = traces()
        let smooth = node.bool("smooth")
        let dot = node.bool("dot")
        let gridLines = Int(max(0, min(12, node.num("grid") ?? 0)))
        let gridColor = Color(dyHex: node.str("gridColor") ?? "#FFFFFF22")
        let phase = Double(min(1, max(0, node.num("phase") ?? 0)))
        let fillOpacity = Double(min(1, max(0, node.num("fillOpacity") ?? 0.4)))
        let fixedMin = node.num("min")
        let fixedMax = node.num("max")
        Canvas { ctx, size in
            guard size.width > 2, size.height > 2, !all.isEmpty else { return }
            var lo = Double.greatestFiniteMagnitude
            var hi = -Double.greatestFiniteMagnitude
            for t in all {
                for v in t.values { lo = min(lo, v); hi = max(hi, v) }
            }
            if let m = fixedMin { lo = Double(m) } else if lo > 0 { lo = 0 }
            if let m = fixedMax { hi = Double(m) }
            if hi - lo < 1e-9 { hi = lo + 1 }
            let pad: CGFloat = 3
            let top = pad
            let bottom = size.height - pad
            let plotH = bottom - top

            if gridLines > 0 {
                for g in 0...gridLines {
                    let y = top + plotH * CGFloat(g) / CGFloat(gridLines)
                    var gp = Path()
                    gp.move(to: CGPoint(x: 0, y: y))
                    gp.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(gp, with: .color(gridColor), lineWidth: 1)
                }
            }

            for t in all {
                let n = t.values.count
                let stepX = size.width / CGFloat(max(1, n - 1))
                let shift = CGFloat(phase) * stepX
                var pts: [CGPoint] = []
                pts.reserveCapacity(n + 1)
                for i in 0..<n {
                    let x = size.width - CGFloat(n - 1 - i) * stepX - shift
                    let norm = (t.values[i] - lo) / (hi - lo)
                    let y = bottom - plotH * CGFloat(min(1, max(0, norm)))
                    pts.append(CGPoint(x: x, y: y))
                }
                if shift > 0.5, let last = pts.last {
                    pts.append(CGPoint(x: size.width, y: last.y))    // hold the newest value until the next sample arrives
                }
                if t.style == "bars" {
                    let bw = max(1, stepX * 0.7)
                    for p in pts.prefix(n) {
                        let r = CGRect(x: p.x - bw / 2, y: p.y, width: bw, height: max(1, bottom - p.y))
                        ctx.fill(Path(roundedRect: r, cornerRadius: min(2, bw / 2)), with: .color(t.color))
                    }
                    continue
                }
                let line = SceneGraph.linePath(pts, smooth: smooth, step: t.style == "step")
                if t.style == "area", let f = pts.first, let l = pts.last {
                    var area = line
                    area.addLine(to: CGPoint(x: l.x, y: bottom))
                    area.addLine(to: CGPoint(x: f.x, y: bottom))
                    area.closeSubpath()
                    let shade = Gradient(colors: [t.color.opacity(fillOpacity), t.color.opacity(0.02)])
                    ctx.fill(area, with: .linearGradient(shade, startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom)))
                }
                ctx.stroke(line, with: .color(t.color), style: StrokeStyle(lineWidth: t.width, lineCap: .round, lineJoin: .round))
                if dot, let l = pts.last {
                    let r = t.width * 1.8
                    ctx.fill(Path(ellipseIn: CGRect(x: l.x - r, y: l.y - r, width: r * 2, height: r * 2)), with: .color(t.color))
                }
            }
        }
        .clipped()
    }
}

// MARK: Gauge (arc or ring)

/// `{ "type": "gauge", "value": 0.42, "style": "arc" | "ring", "color": "...", "track": "...", "thickness": 10 }`
struct SceneGauge: View {
    let node: SceneNode

    private static func arc(center: CGPoint, radius: CGFloat, from: Double, to: Double) -> Path {
        var path = Path()
        let steps = max(2, Int(abs(to - from) / 3))
        for i in 0...steps {
            let a = (from + (to - from) * Double(i) / Double(steps)) * .pi / 180
            let pt = CGPoint(x: center.x + radius * CGFloat(cos(a)), y: center.y + radius * CGFloat(sin(a)))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        return path
    }

    var body: some View {
        let value = Double(min(1, max(0, node.num("value") ?? 0)))
        let color = Color(dyHex: node.str("color") ?? "#7AE7FF")
        let track = Color(dyHex: node.str("track") ?? "#FFFFFF33")
        let thickness = node.num("thickness") ?? 10
        let ring = node.str("style") == "ring"
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            guard side > thickness * 2 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2 - thickness / 2 - 1
            let from = ring ? -90.0 : 135.0
            let span = ring ? 360.0 : 270.0
            let style = StrokeStyle(lineWidth: thickness, lineCap: .round)
            ctx.stroke(SceneGauge.arc(center: center, radius: radius, from: from, to: from + span), with: .color(track), style: style)
            if value > 0.001 {
                ctx.stroke(SceneGauge.arc(center: center, radius: radius, from: from, to: from + span * value), with: .color(color), style: style)
            }
        }
    }
}
