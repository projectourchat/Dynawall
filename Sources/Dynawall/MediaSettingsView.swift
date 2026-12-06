// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct MediaSettingsView: View {
    @ObservedObject var monitor = NowPlayingMonitor.shared
    @ObservedObject var lyrics = LyricsMonitor.shared
    @State private var art: NSImage?
    @State private var now = Date()
    @State private var scriptingMessage = ""
    @State private var scriptingBusy = false
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// The position keeps moving between publishes (the monitor only publishes when it jumps).
    private func position(_ m: MediaInfo) -> Double {
        m.position + (m.playing ? now.timeIntervalSince(monitor.positionStamp) * m.rate : 0)
    }

    private func decodeArt(_ a: MediaArtwork?) -> NSImage? {
        guard let u = a?.url, let comma = u.firstIndex(of: ","),
              let d = Data(base64Encoded: String(u[u.index(after: comma)...])) else { return nil }
        return NSImage(data: d)
    }

    /// (previous, current, next) lyric lines for the position the song is at right now.
    private var lyricWindow: (String, String, String) {
        guard let l = lyrics.lyrics, l.synced, let m = monitor.media, l.trackID == m.trackID, !l.lines.isEmpty else { return ("", "", "") }
        let p = position(m) + lyrics.offset
        var i = -1
        for (k, line) in l.lines.enumerated() where line.t <= p { i = k }
        let prev = i > 0 ? l.lines[i - 1].text : ""
        let cur = i >= 0 ? l.lines[i].text : ""
        let next = i + 1 < l.lines.count ? l.lines[i + 1].text : ""
        return (prev, cur, next)
    }

    private func clock(_ s: Double) -> String {
        let n = max(0, Int(s))
        return "\(n / 60):" + String(format: "%02d", n % 60)
    }

    private func stateText(_ m: MediaInfo) -> String {
        var t = m.playing ? "Playing" : "Paused"
        if m.duration > 0 { t += " · \(clock(position(m))) / \(clock(m.duration))" }
        else if m.estimated { t += " · \(clock(position(m))) (estimated)" }
        return t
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
                                Text(stateText(m))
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
                        let w = lyricWindow
                        if !(w.0 + w.1 + w.2).isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(w.0).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                Text(w.1.isEmpty ? "♪" : "♪ " + w.1).font(.callout.bold()).lineLimit(2)
                                Text(w.2).font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                        }
                        if monitor.media?.estimated == true {
                            Text("The timeline is counted by Dynawall (browser scripting is off). If the lines are early or late, move Timing; it stays right until you seek in the video.")
                                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            Text("Timing").frame(width: 60, alignment: .leading)
                            Slider(value: $lyrics.offset, in: -5...5, step: 0.1)
                            Text(String(format: "%+.1f s", lyrics.offset)).frame(width: 52)
                        }
                        HStack {
                            Button("Search for lyrics again") { lyrics.retry() }
                                .disabled(!lyrics.enabled || monitor.media == nil)
                            Button("Open local lyrics folder") { NSWorkspace.shared.open(LocalLRCProvider.folder) }
                        }
                        Text("Own timing file? Put \"Artist - Title.lrc\" in that folder and press Search again; it is used before LRCLIB.")
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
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
                        HStack {
                            Button("Open Automation settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            Button(scriptingBusy ? "Working…" : "Turn on browser scripting") {
                                guard let b = monitor.providers.first(where: { $0.id == "browser" }) as? BrowserProvider else { return }
                                scriptingBusy = true
                                scriptingMessage = ""
                                DispatchQueue.global(qos: .userInitiated).async {
                                    let msg = b.enableScripting()
                                    DispatchQueue.main.async { scriptingMessage = msg; scriptingBusy = false }
                                }
                            }.disabled(scriptingBusy)
                        }
                        if !scriptingMessage.isEmpty {
                            Text(scriptingMessage).font(.caption).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(6)
                }

                Text("""
                Mods read this through vw.media (title, artist, album, artwork, colour, position, duration, playing) and, if they declare the "media.control" permission, control it with vw.player.

                Apple Music and Spotify work out of the box (macOS asks once for Automation permission). YouTube and YouTube Music work in Safari, Chrome, Brave, Edge, Arc, Vivaldi and Opera: play / pause comes from the sound the browser makes and the timeline is counted by Dynawall, so lyrics follow along. For the exact timeline, seeking and the controls, turn on "Allow JavaScript from Apple Events" (press "Turn on browser scripting", or do it by hand: Chrome-family: View > Developer. Safari: Develop menu, or Safari Settings > Developer; show the Develop menu first under Safari Settings > Advanced > Show features for web developers). Firefox cannot be read.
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
