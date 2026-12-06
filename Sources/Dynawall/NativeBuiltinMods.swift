// Dynawall · by Neoblizz7x
// Built-in mods: Neon Clock and Ports Inspector live here, Player Card is in PlayerCardMod.swift.
// Pure native SwiftUI widgets
// using real NSVisualEffectView system glass (macOS 14+).

import SwiftUI
import AppKit
import Combine

// MARK: - Neon Clock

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

// MARK: - Ports Inspector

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
