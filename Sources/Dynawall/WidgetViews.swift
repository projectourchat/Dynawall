// Dynawall · by Neoblizz7x
import SwiftUI
import Combine

/// The middle layer: everything here sits BEHIND the foreground video
/// and IN FRONT of the background video.
struct WidgetLayerView: View {
    @ObservedObject var store: SettingsStore
    var backdrop: BackdropModel? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(store.widgets) { item in
                    WidgetView(item: item, backdrop: backdrop)
                        .position(x: geo.size.width * CGFloat(item.x),
                                  y: geo.size.height * CGFloat(item.y))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Text that refreshes itself on a timer (works on macOS 11; TimelineView needs macOS 12).
struct TickingText: View {
    let font: Font
    let format: (Date) -> String
    private let timer: Publishers.Autoconnect<Timer.TimerPublisher>
    @State private var now = Date()

    init(interval: TimeInterval, font: Font, format: @escaping (Date) -> String) {
        self.font = font
        self.format = format
        self.timer = Timer.publish(every: interval, on: .main, in: .common).autoconnect()
    }

    var body: some View {
        Text(format(now))
            .font(font)
            .onReceive(timer) { now = $0 }
    }
}

struct WidgetView: View {
    let item: WidgetItem
    var backdrop: BackdropModel? = nil
    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEE, d MMMM"; return f
    }()

    private func text(at d: Date) -> String {
        switch item.kind {
        case .clock: return Self.time.string(from: d)
        case .date: return Self.day.string(from: d)
        case .text: return item.text
        }
    }
    private var string: String { text(at: now) }

    private var font: Font {
        switch item.kind {
        case .clock: return widgetFont(item.fontName, size: CGFloat(item.size), weight: .thin, design: .rounded)
        case .date: return widgetFont(item.fontName, size: CGFloat(item.size) * 0.35, weight: .medium)
        case .text: return widgetFont(item.fontName, size: CGFloat(item.size) * 0.4, weight: .semibold)
        }
    }

    var body: some View {
        let g = item.glass.flatMap { $0.isOn ? $0 : nil }
        let panel = g.flatMap { $0.panel ? $0 : nil }
        return Group {
            if let g = g {
                GlassGlyphs(cfg: g, text: string, font: font, edgeWidth: max(1, CGFloat(item.size) * 0.01), backdrop: backdrop)
            } else {
                Text(string)
                    .font(font)
                    .foregroundColor(Color(hex: item.colorHex))
                    .shadow(color: Color.black.opacity(0.25), radius: 6)
            }
        }
        .opacity(item.opacity)
        .padding(panel.map { CGFloat($0.padding) } ?? 0)
        .background(Group {
            if let p = panel { GlassBackground(cfg: p, backdrop: backdrop) }
        })
        .onReceive(timer) { d in if text(at: d) != string { now = d } }   // redraw only when the text changes
    }
}
