import SwiftUI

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

struct WidgetView: View {
    let item: WidgetItem

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEE, d MMMM"; return f
    }()

    var body: some View {
        Group {
            switch item.kind {
            case .clock:
                TimelineView(.periodic(from: Date(), by: 1)) { ctx in
                    Text(Self.time.string(from: ctx.date))
                        .font(.system(size: CGFloat(item.size), weight: .thin, design: .rounded))
                }
            case .date:
                TimelineView(.periodic(from: Date(), by: 30)) { ctx in
                    Text(Self.day.string(from: ctx.date))
                        .font(.system(size: CGFloat(item.size) * 0.35, weight: .medium))
                }
            case .text:
                Text(item.text)
                    .font(.system(size: CGFloat(item.size) * 0.4, weight: .semibold))
            }
        }
        .foregroundColor(Color(hex: item.colorHex))
        .opacity(item.opacity)
        .shadow(color: .black.opacity(0.25), radius: 6)
    }
}
