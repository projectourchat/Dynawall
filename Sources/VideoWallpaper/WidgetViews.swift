import SwiftUI
import Combine

/// The middle layer: everything here sits BEHIND the foreground video
/// and IN FRONT of the background video.
struct WidgetLayerView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(store.widgets) { item in
                    WidgetView(item: item)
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

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEE, d MMMM"; return f
    }()

    var body: some View {
        let g = item.glass.flatMap { $0.isOn ? $0 : nil }
        return Group {
            switch item.kind {
            case .clock:
                TickingText(interval: 1,
                            font: widgetFont(item.fontName, size: CGFloat(item.size), weight: .thin, design: .rounded)) {
                    Self.time.string(from: $0)
                }
            case .date:
                TickingText(interval: 30,
                            font: widgetFont(item.fontName, size: CGFloat(item.size) * 0.35, weight: .medium)) {
                    Self.day.string(from: $0)
                }
            case .text:
                Text(item.text)
                    .font(widgetFont(item.fontName, size: CGFloat(item.size) * 0.4, weight: .semibold))
            }
        }
        .foregroundColor(Color(hex: item.colorHex))
        .opacity(item.opacity)
        .shadow(color: Color.black.opacity(g == nil ? 0.25 : 0.12), radius: 6)
        .padding(g.map { CGFloat($0.padding) } ?? 0)
        .background(Group {
            if let g = g { GlassBackground(cfg: g) }
        })
    }
}
