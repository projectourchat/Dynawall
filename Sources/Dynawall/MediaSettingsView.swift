// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct MediaSettingsView: View {
    @ObservedObject var monitor = NowPlayingMonitor.shared
    @ObservedObject var lyrics = LyricsMonitor.shared
    @State private var art: NSImage?
    @State private var now = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// The position keeps moving between publishes (the monitor only publishes when it jumps).
    private func position(_ m: MediaInfo) -> Double {
        m.position + (m.playing ? now.timeIntervalSince(monitor.positionStamp) : 0)
    }

    private func decodeArt(_ a: MediaArtwork?) -> NSImage? {
        guard let u = a?.url, let comma = u.firstIndex(of: ","),
              let d = Data(base64Encoded: String(u[u.index(after: comma)...])) else { return nil }
        return NSImage(data: d)
    }

    private var currentLine: String {
        guard let l = lyrics.lyrics, l.synced, let m = monitor.media, l.trackID == m.trackID else { return "" }
        let p = position(m) + lyrics.offset
        return l.lines.last(where: { $0.t <= p })?.text ?? ""
    }

    private func toggle(_ p: MediaProvider) -> Binding<Bool> {
        Binding(get: { monitor.enabled.contains(p.id) },
                set: { on in
                    if on { monitor.enabled.insert(p.id) } else { monitor.enabled.remove(p.id) }
                })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox(label: Text("Now playing").font(.headline)) {
                    HStack(spacing: 12) {
                        Group {
                            if let img = art {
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
                                    ProgressView(value: min(max(position(m), 0), m.duration), total: m.duration)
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

                GroupBox(label: Text("Lyrics").font(.headline)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Find lyrics for the song that is playing", isOn: $lyrics.enabled)
                        Text(lyrics.status).font(.caption).foregroundColor(.secondary)
                        if !currentLine.isEmpty {
                            Text("♪ " + currentLine).font(.callout).lineLimit(2)
                        }
                        HStack {
                            Text("Timing").frame(width: 60, alignment: .leading)
                            Slider(value: $lyrics.offset, in: -5...5, step: 0.1)
                            Text(String(format: "%+.1f s", lyrics.offset)).frame(width: 52)
                        }
                        Text("Positive = lyrics appear earlier. Lyrics come from LRCLIB (lrclib.net): only the song's title, artist, album and length are sent there. Mods read them through vw.lyrics and vw.lyric.")
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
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
        .onAppear { art = decodeArt(monitor.artwork) }
        .onReceive(monitor.$artwork) { art = decodeArt($0) }
        .onReceive(tick) { now = $0 }
    }
}
