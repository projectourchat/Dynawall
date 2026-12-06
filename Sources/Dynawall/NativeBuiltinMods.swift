// Dynawall · by Neoblizz7x
// Six built-in mods rewritten as pure native SwiftUI / Metal widgets
// using real NSVisualEffectView system glass (macOS 14+).

import SwiftUI
import AppKit
import Combine

// MARK: - 1. Player Card

enum PlayerCardMod: DynawallMod {
    static let id = "vw.player-card"
    static let name = "Player Card"
    static let defaultSize = CGSize(width: 360, height: 120)
    static let requiredPermissions: [ModPermission] = [.media]
    static var optionsSchema: [ModOptionDescriptor] {
        [
            .init(id: "compact", label: "Compact", type: "bool", def: .b(false)),
            .init(id: "hideIdle", label: "Hide when idle", type: "bool", def: .b(true)),
            .init(id: "accent", label: "Accent", type: "color", def: .s("#FFFFFF"))
        ]
    }

    static func makeView(context: ModContext) -> AnyView {
        AnyView(PlayerCardView(ctx: context))
    }
}

private struct PlayerCardView: View {
    let ctx: ModContext
    @State private var hover = false

    var body: some View {
        let media = ctx.media
        let idle = media == nil || !(media?.isPlaying ?? false)
        let hide = ctx.bool("hideIdle", default: true) && idle
        let compact = ctx.bool("compact") || ctx.size.height < 100
        let accent = ctx.color("accent", default: .white)

        Group {
            if hide {
                Color.clear
            } else {
                HStack(spacing: 14) {
                    // Artwork
                    Group {
                        if let art = media?.artwork {
                            Image(nsImage: art)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white.opacity(0.12))
                                .overlay(
                                    Image(systemName: "music.note")
                                        .font(.system(size: 22, weight: .light))
                                        .foregroundColor(.white.opacity(0.5))
                                )
                        }
                    }
                    .frame(width: compact ? 56 : 72, height: compact ? 56 : 72)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(media?.title ?? "Nothing playing")
                            .font(.system(size: compact ? 14 : 16, weight: .semibold, design: .rounded))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Text(media?.artist ?? "")
                            .font(.system(size: compact ? 11 : 13, weight: .medium))
                            .foregroundColor(.secondary)
                            .lineLimit(1)

                        // Progress
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.15))
                                Capsule()
                                    .fill(accent.opacity(0.85))
                                    .frame(width: g.size.width * CGFloat(media?.progress ?? 0))
                            }
                        }
                        .frame(height: 3)
                        .padding(.top, 4)
                    }
                    Spacer(minLength: 0)
                }
                .padding(compact ? 10 : 14)
                .background(glassBG)
                .opacity(idle ? 0.55 : 1)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: idle)
            }
        }
        .frame(width: ctx.size.width, height: ctx.size.height)
    }

    @ViewBuilder private var glassBG: some View {
        if let g = ctx.glass, g.isOn {
            GlassBackground(cfg: g)
        } else {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
        }
    }
}

// MARK: - 2. Lyrics

enum LyricsMod: DynawallMod {
    static let id = "vw.lyrics-view"
    static let name = "Lyrics"
    static let defaultSize = CGSize(width: 480, height: 200)
    static let requiredPermissions: [ModPermission] = [.media]
    static var optionsSchema: [ModOptionDescriptor] {
        [
            .init(id: "accent", label: "Active color", type: "color", def: .s("#FFFFFF")),
            .init(id: "dim", label: "Dim others", type: "number", def: .n(0.35), min: 0, max: 1)
        ]
    }

    static func makeView(context: ModContext) -> AnyView {
        AnyView(LyricsView(ctx: context))
    }
}

private struct LyricsView: View {
    let ctx: ModContext

    var body: some View {
        let snap = ctx.lyrics
        let accent = ctx.color("accent")
        let dim = ctx.number("dim", default: 0.35)

        VStack(spacing: 6) {
            if let prev = snap?.previous, !prev.isEmpty {
                Text(prev)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary.opacity(dim))
                    .lineLimit(1)
            }
            Text(snap?.current ?? "♪")
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .foregroundColor(accent)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .animation(.easeInOut(duration: 0.25), value: snap?.current)
            if let next = snap?.next, !next.isEmpty {
                Text(next)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary.opacity(dim))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(Group {
            if let g = ctx.glass, g.isOn { GlassBackground(cfg: g) }
        })
        .frame(width: ctx.size.width, height: ctx.size.height)
    }
}

// MARK: - 3. Neon Clock

enum NeonClockMod: DynawallMod {
    static let id = "vw.neon-hud-clock"
    static let name = "Neon Clock"
    static let defaultSize = CGSize(width: 320, height: 100)
    static var optionsSchema: [ModOptionDescriptor] {
        [
            .init(id: "format", label: "Format", type: "text", def: .s("HH:mm:ss")),
            .init(id: "glow", label: "Glow", type: "number", def: .n(0.7), min: 0, max: 1),
            .init(id: "color", label: "Color", type: "color", def: .s("#A0E0FF"))
        ]
    }

    static func makeView(context: ModContext) -> AnyView {
        AnyView(NeonClockView(ctx: context))
    }
}

private struct NeonClockView: View {
    let ctx: ModContext
    @State private var now = Date()
    private let timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    private static let fmt = DateFormatter()

    /// Plain function (not inside the ViewBuilder body) so the formatter can be configured with statements.
    private static func formatted(_ d: Date, _ format: String) -> String {
        if fmt.dateFormat != format { fmt.dateFormat = format }
        return fmt.string(from: d)
    }

    var body: some View {
        let color = ctx.color("color", default: Color(hex: "#A0E0FF"))
        let glow = ctx.number("glow", default: 0.7)
        let format = ctx.string("format", default: "HH:mm:ss")
        let text = Self.formatted(now, format)

        ZStack {
            if let g = ctx.glass, g.isOn {
                GlassBackground(cfg: g)
            }
            Text(text)
                .font(.system(size: min(ctx.size.height * 0.55, 64), weight: .thin, design: .rounded).monospacedDigit())
                .foregroundColor(color)
                .shadow(color: color.opacity(0.55 * glow), radius: 12)
                .shadow(color: color.opacity(0.25 * glow), radius: 28)
        }
        .frame(width: ctx.size.width, height: ctx.size.height)
        .onReceive(timer) { now = $0 }
    }
}

// MARK: - 4. Particles

enum ParticlesMod: DynawallMod {
    static let id = "vw.particle-field"
    static let name = "Particles"
    static let defaultSize = CGSize(width: 500, height: 400)
    static var optionsSchema: [ModOptionDescriptor] {
        [
            .init(id: "count", label: "Count", type: "number", def: .n(60), min: 10, max: 200),
            .init(id: "speed", label: "Speed", type: "number", def: .n(1), min: 0.2, max: 3),
            .init(id: "color", label: "Color", type: "color", def: .s("#88CCFF"))
        ]
    }

    static func makeView(context: ModContext) -> AnyView {
        AnyView(ParticlesView(ctx: context))
    }
}

private struct Particle: Identifiable {
    let id = UUID()
    var x, y, vx, vy, r, a: Double
}

private struct ParticlesView: View {
    let ctx: ModContext
    @State private var particles: [Particle] = []
    @State private var last = Date()
    private let timer = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()

    var body: some View {
        let color = ctx.color("color", default: .cyan)
        Canvas { gc, size in
            for p in particles {
                let rect = CGRect(x: p.x - p.r, y: p.y - p.r, width: p.r * 2, height: p.r * 2)
                gc.opacity = p.a
                gc.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
        .background(Group {
            if let g = ctx.glass, g.isOn { GlassBackground(cfg: g) }
        })
        .frame(width: ctx.size.width, height: ctx.size.height)
        .onAppear { seed() }
        .onReceive(timer) { tick($0) }
        .onChange(of: ctx.size.width) { _, _ in seed() }
    }

    private func seed() {
        let n = Int(ctx.number("count", default: 60))
        let w = Double(ctx.size.width), h = Double(ctx.size.height)
        particles = (0..<n).map { _ in
            Particle(
                x: .random(in: 0...w), y: .random(in: 0...h),
                vx: .random(in: -30...30), vy: .random(in: -40...10),
                r: .random(in: 1.2...3.5), a: .random(in: 0.25...0.85)
            )
        }
        last = Date()
    }

    private func tick(_ now: Date) {
        let dt = min(0.05, now.timeIntervalSince(last))
        last = now
        let speed = ctx.number("speed", default: 1)
        let w = Double(ctx.size.width), h = Double(ctx.size.height)
        for i in particles.indices {
            particles[i].x += particles[i].vx * dt * speed
            particles[i].y += particles[i].vy * dt * speed
            if particles[i].x < -10 { particles[i].x = w + 10 }
            if particles[i].x > w + 10 { particles[i].x = -10 }
            if particles[i].y < -10 { particles[i].y = h + 10 }
            if particles[i].y > h + 10 { particles[i].y = -10 }
        }
    }
}

// MARK: - 5. Audio Visualizer

enum AudioVisualizerMod: DynawallMod {
    static let id = "vw.audio-visualizer"
    static let name = "Audio Visualizer"
    static let defaultSize = CGSize(width: 480, height: 160)
    static let requiredPermissions: [ModPermission] = [.audio]
    static var optionsSchema: [ModOptionDescriptor] {
        [
            .init(id: "style", label: "Style", type: "text", def: .s("bars")),
            .init(id: "color", label: "Color", type: "color", def: .s("#5CE1FF")),
            .init(id: "mirror", label: "Mirror", type: "bool", def: .b(true))
        ]
    }

    static func makeView(context: ModContext) -> AnyView {
        AnyView(AudioVisualizerView(ctx: context))
    }
}

private struct AudioVisualizerView: View {
    let ctx: ModContext
    @ObservedObject private var spectrum = AudioSpectrumProvider.shared
    @State private var retained = false

    var body: some View {
        let color = ctx.color("color", default: Color(hex: "#5CE1FF"))
        let levels = spectrum.levels
        let mirror = ctx.bool("mirror", default: true)

        Canvas { gc, size in
            let n = levels.count
            guard n > 0 else { return }
            let barW = size.width / CGFloat(n)
            for i in 0..<n {
                let v = CGFloat(levels[i])
                let h = max(2, v * size.height * 0.9)
                let x = CGFloat(i) * barW
                let y = mirror ? (size.height - h) / 2 : size.height - h
                let rect = CGRect(x: x + 1, y: y, width: max(1, barW - 2), height: h)
                gc.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color.opacity(0.35 + 0.65 * Double(v))))
            }
        }
        .background(Group {
            if let g = ctx.glass, g.isOn { GlassBackground(cfg: g) }
        })
        .frame(width: ctx.size.width, height: ctx.size.height)
        .onAppear {
            if !retained { spectrum.retain(); retained = true }
        }
        .onDisappear {
            if retained { spectrum.release(); retained = false }
        }
    }
}

// MARK: - 6. Ports Inspector

enum PortsInspectorMod: DynawallMod {
    static let id = "dy.ports-inspector"
    static let name = "Ports Inspector"
    static let defaultSize = CGSize(width: 420, height: 280)
    static let requiredPermissions: [ModPermission] = [.systemMetrics]
    static var optionsSchema: [ModOptionDescriptor] {
        [
            .init(id: "refresh", label: "Refresh (s)", type: "number", def: .n(2), min: 1, max: 10)
        ]
    }

    static func makeView(context: ModContext) -> AnyView {
        AnyView(PortsInspectorView(ctx: context))
    }
}

private struct PortRow: Identifiable {
    let id: String
    let proto: String
    let local: String
    let remote: String
    let state: String
}

private struct PortsInspectorView: View {
    let ctx: ModContext
    @State private var rows: [PortRow] = []
    @State private var timer: Timer?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PORTS")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.secondary)
                Spacer()
                Text("\(rows.count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.3)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(rows.prefix(40)) { r in
                        HStack(spacing: 8) {
                            Text(r.proto)
                                .frame(width: 36, alignment: .leading)
                                .foregroundColor(.cyan)
                            Text(r.local)
                                .frame(minWidth: 100, alignment: .leading)
                            Text(r.state)
                                .foregroundColor(r.state == "LISTEN" ? .green : .secondary)
                                .frame(width: 70, alignment: .leading)
                            Text(r.remote)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                    }
                }
            }
        }
        .background(Group {
            if let g = ctx.glass, g.isOn { GlassBackground(cfg: g) }
            else { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial) }
        })
        .frame(width: ctx.size.width, height: ctx.size.height)
        .onAppear { refresh(); startTimer() }
        .onDisappear { timer?.invalidate() }
    }

    private func startTimer() {
        let secs = max(1, ctx.number("refresh", default: 2))
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: secs, repeats: true) { _ in refresh() }
    }

    private func refresh() {
        // Lightweight sample of listening ports via shell (safe, read-only)
        DispatchQueue.global(qos: .utility).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            task.arguments = ["-iTCP", "-sTCP:LISTEN", "-P", "-n"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            try? task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8) ?? ""
            var out: [PortRow] = []
            for line in text.split(separator: "\n").dropFirst() {
                let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                guard parts.count >= 9 else { continue }
                let name = parts[0]
                let proto = parts[7].contains("TCP") ? "TCP" : "UDP"
                let addr = parts[8]
                out.append(PortRow(id: "\(name)-\(addr)", proto: proto, local: addr, remote: name, state: "LISTEN"))
            }
            DispatchQueue.main.async { rows = out }
        }
    }
}
