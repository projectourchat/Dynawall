// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct PerformanceSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var optimizer = VideoOptimizer.shared
    @State private var cacheText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox(label: Text("Video optimizer").font(.headline)) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Every video you pick is checked. If it is bigger or heavier than your screen needs, it is re-encoded once to your screen's resolution, at most 60 fps, with a matching bitrate, and cached. Efficient files are played as they are.")
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)

                        Picker("Quality", selection: $store.perf.quality) {
                            Text("Efficient (up to 1080p)").tag("efficient")
                            Text("Balanced (up to 1440p)").tag("balanced")
                            Text("Crisp (up to 4K)").tag("crisp")
                        }
                        Picker("Codec", selection: $store.perf.codec) {
                            Text("Auto (H.264, hardware on every Intel Mac)").tag("auto")
                            Text("HEVC (smaller file, needs hardware HEVC)").tag("hevc")
                            Text("H.264").tag("h264")
                        }
                        ForEach(["back", "front"], id: \.self) { role in
                            jobRow(role)
                        }
                        HStack {
                            Text(cacheText).font(.caption).foregroundColor(.secondary)
                            Spacer()
                            Button("Clear optimized cache") {
                                optimizer.clearCache(keeping: Set(WallpaperController.activeFiles))
                                refreshCache()
                            }
                        }
                    }.padding(6)
                }

                GroupBox(label: Text("Pause to save power").font(.headline)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Pause when windows cover the desktop", isOn: $store.perf.pauseWhenCovered)
                        Toggle("Pause in Low Power Mode", isOn: $store.perf.pauseInLowPower)
                        Toggle("Pause on battery", isOn: $store.perf.pauseOnBattery)
                        Text("It also pauses by itself while the display sleeps, the Mac is locked or the screen saver runs.")
                            .font(.caption).foregroundColor(.secondary)
                    }.padding(6)
                }

                GroupBox(label: Text("Background work").font(.headline)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Menu bar tint follows the video", selection: $store.perf.tintSyncSeconds) {
                            Text("Off").tag(0.0)
                            Text("Every 5 seconds").tag(5.0)
                            Text("Every 15 seconds").tag(15.0)
                            Text("Every 60 seconds").tag(60.0)
                        }
                        Picker("Glass text backdrop refresh", selection: $store.perf.glassFeedSeconds) {
                            Text("Every 0.5 s (smoothest)").tag(0.5)
                            Text("Every 1.5 s").tag(1.5)
                            Text("Every 4 s").tag(4.0)
                        }
                    }.padding(6)
                }
            }.padding(20)
        }
        .onAppear(perform: refreshCache)
    }

    @ViewBuilder private func jobRow(_ role: String) -> some View {
        let name = role == "back" ? "Background" : "Foreground"
        if let p = optimizer.progress[role] {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(name): \(p.title)").font(.caption).lineLimit(2)
                    Spacer()
                    Button("Cancel") { optimizer.cancel(role: role) }
                }
                ProgressView(value: p.fraction)
            }
        } else if let n = optimizer.notes[role] {
            Text("\(name): \(n)").font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func refreshCache() {
        let mb = Double(optimizer.cacheBytes()) / 1_048_576
        cacheText = String(format: "Cache: %.0f MB", mb)
    }
}
