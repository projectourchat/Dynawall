// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct MediaSettingsView: View {
    @ObservedObject var monitor = NowPlayingMonitor.shared

    private func toggle(_ p: MediaProvider) -> Binding<Bool> {
        Binding(get: { monitor.enabled.contains(p.id) },
                set: { on in
                    if on { monitor.enabled.insert(p.id) } else { monitor.enabled.remove(p.id) }
                })
    }

    private var artImage: NSImage? {
        guard let u = monitor.artwork?.url, let comma = u.firstIndex(of: ","),
              let d = Data(base64Encoded: String(u[u.index(after: comma)...])) else { return nil }
        return NSImage(data: d)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox(label: Text("Now playing").font(.headline)) {
                    HStack(spacing: 12) {
                        Group {
                            if let img = artImage {
                                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                            } else {
                                Rectangle().fill(Color.gray.opacity(0.25))
                            }
                        }
                        .frame(width: 72, height: 72)
                        .clipped()
                        .cornerRadius(8)

                        VStack(alignment: .leading, spacing: 4) {
                            if let m = monitor.media {
                                Text(m.title).bold().lineLimit(1)
                                Text(m.artist.isEmpty ? m.source : "\(m.artist) · \(m.source)")
                                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
                                if m.duration > 0 {
                                    ProgressView(value: min(max(m.position, 0), m.duration), total: m.duration)
                                }
                                Text(m.playing ? "Playing" : "Paused")
                                    .font(.caption).foregroundColor(.secondary)
                            } else {
                                Text("Nothing playing").foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        HStack {
                            Button("⏮") { monitor.send(.previous) }
                            Button("⏯") { monitor.send(.toggle) }
                            Button("⏭") { monitor.send(.next) }
                        }.disabled(!(monitor.media?.canControl ?? false))
                    }.padding(6)
                }

                GroupBox(label: Text("Sources").font(.headline)) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(monitor.providers, id: \.id) { p in
                            VStack(alignment: .leading, spacing: 2) {
                                Toggle(p.title, isOn: toggle(p))
                                Text(monitor.status[p.id] ?? "…")
                                    .font(.caption).foregroundColor(.secondary)
                                    .padding(.leading, 20)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Button("Open Automation settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }.padding(6)
                }

                Text("""
                Mods read this through vw.media (title, artist, album, artwork, colour, position, duration, playing) and, if they declare the "media.control" permission, control it with vw.player.

                Apple Music and Spotify work out of the box (macOS asks once for Automation permission). For YouTube and YouTube Music in Chrome, Brave, Edge, Arc, Vivaldi, Opera or Safari, turn on "Allow JavaScript from Apple Events": Chrome-family: View > Developer. Safari: Develop menu (enable it in Safari Settings > Advanced). Without it only the title and thumbnail are available, and the track shows as paused. Firefox cannot be read.
                """)
                    .font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(20)
        }
    }
}
