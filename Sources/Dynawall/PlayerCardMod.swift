// Dynawall · by Neoblizz7x
// Player Card: now-playing card with a working timeline (straight or wave), time numbers,
// synced lyrics (inside the card or as a separate card), native frosted text / symbols
// and a bar visualizer around the thumbnail (default / bass only / treble only).

import SwiftUI
import AppKit

// MARK: - Mod definition

enum PlayerCardMod: DynawallMod {
    static let id = "vw.player-card"
    static let name = "Player Card"
    static let defaultSize = CGSize(width: 380, height: 190)
    static let requiredPermissions: [ModPermission] = [.media, .audio]

    static let optionsSchema: [ModOptionDescriptor] = [
        // Show on card
        .init(id: "showArt", label: "Thumbnail", type: "bool", def: .b(true), section: "Show on card"),
        .init(id: "showTitle", label: "Song title", type: "bool", def: .b(true)),
        .init(id: "showArtist", label: "Artist", type: "bool", def: .b(true)),
        .init(id: "showTimeline", label: "Timeline", type: "bool", def: .b(true)),
        .init(id: "showTimes", label: "Time numbers", type: "bool", def: .b(true)),
        .init(id: "showLyrics", label: "Lyrics", type: "bool", def: .b(true)),
        .init(id: "showVisualizer", label: "Audio visualizer around thumbnail", type: "bool", def: .b(true)),

        // Layout
        .init(id: "compact", label: "Compact", type: "bool", def: .b(false), section: "Layout"),
        .init(id: "hideIdle", label: "Hide when idle", type: "bool", def: .b(true)),
        .init(id: "lyricsMode", label: "Lyrics", type: "choice", def: .s("inside"),
              choices: ["inside|In the card", "separate|Separate card"], showIf: "showLyrics=true"),
        .init(id: "lyricsPosition", label: "Lyrics card", type: "choice", def: .s("below"),
              choices: ["below|Below the card", "above|Above the card"], showIf: "showLyrics=true&lyricsMode=separate"),
        .init(id: "lyricsBox", label: "Frosted blur box around lyrics", type: "bool", def: .b(true),
              showIf: "showLyrics=true&lyricsMode=separate"),

        // Timeline
        .init(id: "timelineStyle", label: "Timeline style", type: "choice", def: .s("straight"),
              choices: ["straight|Straight", "wave|Wave"], showIf: "showTimeline=true", section: "Timeline"),
        .init(id: "accent", label: "Timeline color", type: "color", def: .s("#FFFFFF")),

        // Text
        .init(id: "textOpacity", label: "Text opacity", type: "number", def: .n(1), min: 0.2, max: 1, section: "Text"),
        .init(id: "frostText", label: "Native frosted text", type: "bool", def: .b(false)),
        .init(id: "frostSymbols", label: "Native frosted symbols", type: "bool", def: .b(false)),
        .init(id: "frostStyle", label: "Frost style", type: "choice", def: .s("bright"),
              choices: ["frosted|Frosted", "bright|Bright", "liquid|Liquid"], showIf: "frostText=true|frostSymbols=true"),

        // Visualizer
        .init(id: "vizMode", label: "React to", type: "choice", def: .s("default"),
              choices: ["default|Default", "bass|Bass only", "treble|Treble only"],
              showIf: "showVisualizer=true", section: "Audio visualizer"),
        .init(id: "vizColor", label: "Bar color", type: "color", def: .s("#FFFFFF"), showIf: "showVisualizer=true"),
        .init(id: "vizSensitivity", label: "Sensitivity", type: "number", def: .n(1), min: 0.5, max: 2.5,
              showIf: "showVisualizer=true")
    ]

    static let defaults: [String: Scalar] = Dictionary(
        uniqueKeysWithValues: optionsSchema.compactMap { o in o.def.map { (o.id, $0) } })

    static func defBool(_ k: String) -> Bool { if case .b(let v)? = defaults[k] { return v }; return false }
    static func defNum(_ k: String) -> Double { if case .n(let v)? = defaults[k] { return v }; return 0 }
    static func defStr(_ k: String) -> String { if case .s(let v)? = defaults[k] { return v }; return "" }

    static func makeView(context: ModContext) -> AnyView {
        AnyView(PlayerCardView(ctx: context))
    }
}

// MARK: - Settings snapshot (defaults come from the schema above, so Settings and the card always agree)

enum VizMode: String { case full, bass, treble }

struct PlayerCardConfig: Equatable {
    var compact: Bool
    var hideIdle: Bool
    var showArt: Bool
    var showTitle: Bool
    var showArtist: Bool
    var showTimeline: Bool
    var showTimes: Bool
    var showLyrics: Bool
    var showViz: Bool
    var lyricsSeparate: Bool
    var lyricsAbove: Bool
    var lyricsBox: Bool
    var wave: Bool
    var accent: Color
    var textOpacity: Double
    var frostText: Bool
    var frostSymbols: Bool
    var frostStyle: GlassStyle
    var vizMode: VizMode
    var vizColor: Color
    var vizGain: Double

    init(_ ctx: ModContext) {
        func b(_ k: String) -> Bool { ctx.bool(k, default: PlayerCardMod.defBool(k)) }
        func n(_ k: String) -> Double { ctx.number(k, default: PlayerCardMod.defNum(k)) }
        func s(_ k: String) -> String { ctx.string(k, default: PlayerCardMod.defStr(k)) }
        compact = b("compact") || ctx.size.height < 100
        hideIdle = b("hideIdle")
        showArt = b("showArt")
        showTitle = b("showTitle")
        showArtist = b("showArtist")
        showTimeline = b("showTimeline")
        showTimes = b("showTimes")
        showLyrics = b("showLyrics")
        showViz = b("showVisualizer") && b("showArt")
        lyricsSeparate = s("lyricsMode") == "separate"
        lyricsAbove = s("lyricsPosition") == "above"
        lyricsBox = b("lyricsBox")
        wave = s("timelineStyle") == "wave"
        accent = ctx.color("accent", default: .white)
        textOpacity = min(1, max(0.05, n("textOpacity")))
        frostText = b("frostText")
        frostSymbols = b("frostSymbols")
        frostStyle = GlassStyle(rawValue: s("frostStyle")) ?? .bright
        switch s("vizMode") {
        case "bass": vizMode = .bass
        case "treble": vizMode = .treble
        default: vizMode = .full
        }
        vizColor = ctx.color("vizColor", default: .white)
        vizGain = n("vizSensitivity")
    }

    var frostCfg: GlassConfig { GlassConfig.preset(frostStyle == .off ? .bright : frostStyle) }
}

// MARK: - Native frosted shape (text or symbol filled with system glass)

/// Like GlassGlyphs, but sized by the content itself (GlassGlyphs fills all the room it is given), so it
/// sits correctly inside stacks, and it works for symbols as well as text.
struct FrostShape<Content: View>: View {
    let cfg: GlassConfig
    var edge: CGFloat = 0.8
    @ViewBuilder let content: () -> Content

    var body: some View {
        let dark = cfg.style == .frosted
        let liquid = cfg.style == .liquid
        content()
            .hidden()
            .overlay(
                ZStack {
                    GlassBlur(dark: dark, blur: cfg.blur, style: cfg.style)
                    Color(hex: cfg.tint).opacity(cfg.tintOpacity)
                    if liquid {
                        LinearGradient(
                            gradient: Gradient(colors: [Color.white.opacity(0.48), Color.white.opacity(0.06)]),
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                .mask(content().foregroundColor(.black))
            )
            .overlay(rim(Color.white.opacity(min(1, (dark ? 0.45 : 0.9) * cfg.highlight * (0.35 + cfg.border))),
                         dx: edge, dy: edge))
            .overlay(rim(Color.black.opacity(0.28 * cfg.border), dx: -edge, dy: -edge))
    }

    /// Only the part of the shape not covered by a copy of itself shifted by (dx, dy): a thin bevel edge.
    private func rim(_ color: Color, dx: CGFloat, dy: CGFloat) -> some View {
        content()
            .foregroundColor(color)
            .mask(
                ZStack {
                    Rectangle()
                    content().offset(x: dx, y: dy).blendMode(.destinationOut)
                }
                .compositingGroup()
            )
    }
}

/// One piece of card text. Plain, or filled with native frost; always with the text opacity.
private struct CardText: View {
    let text: String
    let size: CGFloat
    let cfg: PlayerCardConfig
    var weight: Font.Weight = .medium
    var design: Font.Design = .rounded
    var secondary = false
    var lines = 1
    var align: TextAlignment = .leading
    var mono = false
    var symbol = false          // follows "frosted symbols" instead of "frosted text"

    var body: some View {
        let base = Font.system(size: size, weight: weight, design: design)
        let font = mono ? base.monospacedDigit() : base
        let frost = symbol ? cfg.frostSymbols : cfg.frostText
        Group {
            if frost {
                FrostShape(cfg: cfg.frostCfg) {
                    Text(text).font(font).lineLimit(lines).multilineTextAlignment(align)
                }
            } else {
                Text(text)
                    .font(font)
                    .foregroundColor(secondary ? .secondary : .primary)
                    .lineLimit(lines)
                    .multilineTextAlignment(align)
            }
        }
        .opacity(cfg.textOpacity * (secondary ? 0.85 : 1))
    }
}

// MARK: - Card

private struct PlayerCardView: View {
    let ctx: ModContext

    var body: some View {
        let cfg = PlayerCardConfig(ctx)
        let media = ctx.media
        let idle = media == nil || !(media?.isPlaying ?? false)

        Group {
            if cfg.hideIdle && idle {
                Color.clear
            } else {
                content(cfg, media, idle)
            }
        }
        .frame(width: ctx.size.width, height: ctx.size.height)
    }

    @ViewBuilder private func content(_ cfg: PlayerCardConfig, _ media: NowPlayingInfo?, _ idle: Bool) -> some View {
        let separate = cfg.showLyrics && cfg.lyricsSeparate
        let inside = cfg.showLyrics && !cfg.lyricsSeparate
        if separate {
            VStack(spacing: 10) {
                if cfg.lyricsAbove { lyricsPanel(cfg, media, idle) }
                card(cfg, media, idle, lyricsInside: false)
                    .fixedSize(horizontal: false, vertical: true)
                if !cfg.lyricsAbove { lyricsPanel(cfg, media, idle) }
            }
        } else {
            card(cfg, media, idle, lyricsInside: inside)
        }
    }

    private func card(_ cfg: PlayerCardConfig, _ media: NowPlayingInfo?, _ idle: Bool, lyricsInside: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if cfg.showArt || cfg.showTitle || cfg.showArtist {
                HStack(spacing: 12) {
                    if cfg.showArt { ArtworkBlock(ctx: ctx, cfg: cfg) }
                    if cfg.showTitle || cfg.showArtist {
                        VStack(alignment: .leading, spacing: 3) {
                            if cfg.showTitle {
                                CardText(text: media?.title ?? "Nothing playing", size: cfg.compact ? 14 : 16, cfg: cfg,
                                         weight: .semibold)
                            }
                            if cfg.showArtist, let artist = media?.artist, !artist.isEmpty {
                                CardText(text: artist, size: cfg.compact ? 11 : 13, cfg: cfg, secondary: true)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            if let m = media, cfg.showTimeline || cfg.showTimes {
                CardTimeline(ctx: ctx, cfg: cfg, media: m)
            }
            if lyricsInside {
                CardLyrics(ctx: ctx, cfg: cfg, media: media, roomy: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(cfg.compact ? 10 : 14)
        .frame(maxWidth: .infinity, maxHeight: lyricsInside ? CGFloat.infinity : nil, alignment: .topLeading)
        .background(boxBG)
        .opacity(idle ? 0.55 : 1)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: idle)
    }

    private func lyricsPanel(_ cfg: PlayerCardConfig, _ media: NowPlayingInfo?, _ idle: Bool) -> some View {
        CardLyrics(ctx: ctx, cfg: cfg, media: media, roomy: true)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Group {
                if cfg.lyricsBox { boxBG }
            })
            .opacity(idle ? 0.55 : 1)
    }

    /// The card's own glass (the instance glass if it is on, otherwise a system material).
    @ViewBuilder private var boxBG: some View {
        if let g = ctx.glass, g.isOn {
            GlassBackground(cfg: g)
        } else {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial)
        }
    }
}

// MARK: - Artwork + bar visualizer ring

private enum PCLayout {
    static let ringPad: CGFloat = 12      // room around the thumbnail for the bars
    static let artRadius: CGFloat = 12
}

private struct ArtworkBlock: View {
    let ctx: ModContext
    let cfg: PlayerCardConfig

    var body: some View {
        let art: CGFloat = cfg.compact ? 52 : 68
        let pad: CGFloat = cfg.showViz ? PCLayout.ringPad : 0
        ZStack {
            if cfg.showViz { ArtVisualizer(art: art, pad: pad, cfg: cfg) }
            artwork(art)
                .frame(width: art, height: art)
                .clipShape(RoundedRectangle(cornerRadius: PCLayout.artRadius, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        }
        .frame(width: art + 2 * pad, height: art + 2 * pad)
    }

    @ViewBuilder private func artwork(_ size: CGFloat) -> some View {
        if let img = ctx.media?.artwork {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            RoundedRectangle(cornerRadius: PCLayout.artRadius, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .overlay(
                    Group {
                        if cfg.frostSymbols {
                            FrostShape(cfg: cfg.frostCfg) {
                                Image(systemName: "music.note").font(.system(size: 22, weight: .light))
                            }
                        } else {
                            Image(systemName: "music.note")
                                .font(.system(size: 22, weight: .light))
                                .foregroundColor(.white.opacity(0.5))
                        }
                    }
                    .opacity(cfg.textOpacity)
                )
        }
    }
}

/// Points along the left half of a rounded rectangle, starting at the bottom centre and ending at the top
/// centre, each with the direction pointing away from the shape. The right half is the mirror image.
private struct RingGeometry {
    let rect: CGRect
    let r: CGFloat

    private var straightW: CGFloat { rect.width - 2 * r }
    private var straightH: CGFloat { rect.height - 2 * r }
    private var arc: CGFloat { .pi * r / 2 }
    var halfLength: CGFloat { straightW + straightH + 2 * arc }

    func sample(_ distance: CGFloat) -> (p: CGPoint, n: CGPoint) {
        var d = distance
        let halfW = straightW / 2
        if d <= halfW {
            return (CGPoint(x: rect.midX - d, y: rect.maxY), CGPoint(x: 0, y: 1))
        }
        d -= halfW
        if d <= arc {
            let th = CGFloat.pi / 2 + d / r
            let c = CGPoint(x: rect.minX + r, y: rect.maxY - r)
            let n = CGPoint(x: cos(th), y: sin(th))
            return (CGPoint(x: c.x + r * n.x, y: c.y + r * n.y), n)
        }
        d -= arc
        if d <= straightH {
            return (CGPoint(x: rect.minX, y: rect.maxY - r - d), CGPoint(x: -1, y: 0))
        }
        d -= straightH
        if d <= arc {
            let th = CGFloat.pi + d / r
            let c = CGPoint(x: rect.minX + r, y: rect.minY + r)
            let n = CGPoint(x: cos(th), y: sin(th))
            return (CGPoint(x: c.x + r * n.x, y: c.y + r * n.y), n)
        }
        d -= arc
        return (CGPoint(x: min(rect.midX, rect.minX + r + d), y: rect.minY), CGPoint(x: 0, y: -1))
    }
}

private struct ArtVisualizer: View {
    let art: CGFloat
    let pad: CGFloat
    let cfg: PlayerCardConfig
    @ObservedObject private var spectrum = AudioSpectrumProvider.shared

    var body: some View {
        let levels = spectrum.levels
        let total = art + 2 * pad
        let color = cfg.vizColor
        let mode = cfg.vizMode
        let gain = Float(cfg.vizGain)
        let pad = self.pad
        let art = self.art

        Canvas { gc, _ in
            let rect = CGRect(x: pad, y: pad, width: art, height: art)
            let geo = RingGeometry(rect: rect, r: PCLayout.artRadius)
            let half = geo.halfLength
            let count = max(8, Int(half / 5.5))
            let gap: CGFloat = 2.5
            let maxBar = max(2, pad - gap - 1.5)

            for i in 0..<count {
                let s = (CGFloat(i) + 0.5) / CGFloat(count)     // 0 = bottom centre … 1 = top centre
                let v = CGFloat(Self.level(at: Float(s), levels: levels, mode: mode, gain: gain))
                let len = 1.2 + v * (maxBar - 1.2)
                let hit = geo.sample(s * half)
                for mirror in [false, true] {
                    let px = mirror ? 2 * rect.midX - hit.p.x : hit.p.x
                    let nx = mirror ? -hit.n.x : hit.n.x
                    var path = Path()
                    path.move(to: CGPoint(x: px + nx * gap, y: hit.p.y + hit.n.y * gap))
                    path.addLine(to: CGPoint(x: px + nx * (gap + len), y: hit.p.y + hit.n.y * (gap + len)))
                    gc.stroke(path,
                              with: .color(color.opacity(0.35 + 0.65 * Double(v))),
                              style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                }
            }
        }
        .frame(width: total, height: total)
        .allowsHitTesting(false)
        .onAppear { spectrum.retain() }
        .onDisappear { spectrum.release() }
    }

    /// Bass uses the lowest bands, treble the highest, default the whole range; bars at the bottom of the
    /// ring are the low end of the chosen range, bars at the top the high end.
    private static func level(at s: Float, levels: [Float], mode: VizMode, gain: Float) -> Float {
        let n = levels.count
        guard n > 1 else { return 0 }
        let lo: Float, hi: Float
        switch mode {
        case .bass: lo = 0; hi = 11
        case .treble: lo = 36; hi = Float(n - 1)
        case .full: lo = 0; hi = Float(n - 1)
        }
        let pos = lo + s * (hi - lo)
        let i = min(n - 1, max(0, Int(pos)))
        let f = pos - Float(i)
        let a = levels[i]
        let b = levels[min(n - 1, i + 1)]
        let v = a + (b - a) * f
        return min(1, powf(max(0, v), 1.3) * gain)
    }
}

// MARK: - Timeline (straight or wave) and time numbers

private func clockString(_ seconds: Double) -> String {
    let n = max(0, Int(seconds.isFinite ? seconds : 0))
    if n >= 3600 { return String(format: "%d:%02d:%02d", n / 3600, (n % 3600) / 60, n % 60) }
    return String(format: "%d:%02d", n / 60, n % 60)
}

private struct CardTimeline: View {
    let ctx: ModContext
    let cfg: PlayerCardConfig
    let media: NowPlayingInfo

    var body: some View {
        let dur = media.duration ?? 0
        let live = dur <= 0
        let running = media.isPlaying && !ctx.isPaused
        // wave moves smoothly; straight only needs a few updates per second
        TimelineView(.animation(minimumInterval: cfg.wave ? 1.0 / 30.0 : 0.25, paused: !running)) { tl in
            let pos = media.position(at: tl.date)
            let progress = live ? 0 : min(1, max(0, pos / dur))
            VStack(spacing: 3) {
                if cfg.showTimeline {
                    TimelineBar(progress: progress, wave: cfg.wave && !live, color: cfg.accent,
                                phase: tl.date.timeIntervalSinceReferenceDate, showKnob: !live)
                        .frame(height: cfg.wave ? 12 : 8)
                }
                if cfg.showTimes {
                    HStack {
                        CardText(text: clockString(pos), size: 10, cfg: cfg, mono: true)
                        Spacer(minLength: 0)
                        CardText(text: live ? "LIVE" : clockString(dur), size: 10, cfg: cfg, mono: true)
                    }
                }
            }
        }
    }
}

private struct TimelineBar: View {
    let progress: Double
    let wave: Bool
    let color: Color
    let phase: Double
    let showKnob: Bool

    var body: some View {
        Canvas { gc, size in
            let midY = size.height / 2
            let x = max(0, min(size.width, size.width * CGFloat(progress)))
            let line: CGFloat = 3

            // what is left of the song
            var rest = Path()
            rest.move(to: CGPoint(x: x, y: midY))
            rest.addLine(to: CGPoint(x: size.width, y: midY))
            gc.stroke(rest, with: .color(Color.white.opacity(0.22)),
                      style: StrokeStyle(lineWidth: line, lineCap: .round))

            // what has played
            var played = Path()
            played.move(to: CGPoint(x: 0, y: midY))
            if wave {
                let amp: CGFloat = max(1, min(4, size.height / 2 - 2))
                let k = 2 * CGFloat.pi / 22                       // one wave every 22 pt
                let ph = CGFloat((phase * 4).truncatingRemainder(dividingBy: 2 * Double.pi))
                var xx: CGFloat = 0
                while xx <= x {
                    let taper = min(1, (x - xx) / 16)             // flattens into the knob
                    let y = midY + sin(xx * k - ph) * amp * taper
                    played.addLine(to: CGPoint(x: xx, y: y))
                    xx += 2
                }
                played.addLine(to: CGPoint(x: x, y: midY))
            } else {
                played.addLine(to: CGPoint(x: x, y: midY))
            }
            gc.stroke(played, with: .color(color),
                      style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))

            if showKnob {
                gc.fill(Path(ellipseIn: CGRect(x: x - 4, y: midY - 4, width: 8, height: 8)), with: .color(color))
            }
        }
    }
}

// MARK: - Lyrics

private struct CardLyrics: View {
    let ctx: ModContext
    let cfg: PlayerCardConfig
    let media: NowPlayingInfo?
    let roomy: Bool         // separate lyrics card: show the lines before and after as well

    var body: some View {
        if let lyrics = ctx.lyrics {
            let running = (media?.isPlaying ?? false) && !ctx.isPaused
            TimelineView(.animation(minimumInterval: 0.15, paused: !running)) { tl in
                let pos = media?.position(at: tl.date) ?? 0
                let w = lyrics.window(at: pos)
                LyricsLines(prev: w.prev,
                            cur: w.cur.isEmpty ? lyrics.placeholder : w.cur,
                            next: w.next,
                            roomy: roomy,
                            cfg: cfg)
                    .equatable()
            }
        } else {
            LyricsLines(prev: "", cur: "Lyrics are turned off (Settings > Media)", next: "", roomy: roomy, cfg: cfg)
                .equatable()
        }
    }
}

private struct LyricsLines: View, Equatable {
    let prev: String
    let cur: String
    let next: String
    let roomy: Bool
    let cfg: PlayerCardConfig

    var body: some View {
        let big: CGFloat = roomy ? 18 : (cfg.compact ? 13 : 15)
        let small: CGFloat = roomy ? 13 : 11
        let isNote = cur == "♪"
        VStack(spacing: 5) {
            if roomy && !prev.isEmpty {
                CardText(text: prev, size: small, cfg: cfg, secondary: true, lines: 1, align: .center)
            }
            CardText(text: cur, size: big, cfg: cfg, weight: .semibold, lines: roomy ? 3 : 2,
                     align: .center, symbol: isNote)
            if !next.isEmpty {
                CardText(text: next, size: small, cfg: cfg, secondary: true, lines: 1, align: .center)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.25), value: cur)
    }
}
