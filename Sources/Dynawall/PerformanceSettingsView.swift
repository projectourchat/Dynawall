// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct PerformanceSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var optimizer = VideoOptimizer.shared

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
                    }.padding(6)
                }

                cacheBox

                GroupBox(label: Text("Smoothness while using the app").font(.headline)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Mod animation speed", selection: $store.perf.modFPS) {
                            Text("15 fps (lowest load)").tag(15.0)
                            Text("30 fps (recommended)").tag(30.0)
                            Text("60 fps").tag(60.0)
                        }
                        Text("Native widgets and panels use macOS system materials (NSVisualEffectView). WindowServer performs a single-pass GPU-accelerated backdrop blur with its own caching. Mods are still rate-limited to the frame rate below.")
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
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
                        Picker("Mod glass backdrop refresh", selection: $store.perf.glassFeedSeconds) {
                            Text("Every 2 s").tag(2.0)
                            Text("Every 3 s").tag(3.0)
                            Text("Every 6 s").tag(6.0)
                        }
                        Text("Only used by web mods (WKWebView cannot sample the desktop). Native glass is handled entirely by WindowServer.")
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(6)
                }
            }.padding(20)
        }
        .onAppear { optimizer.refreshCache() }
    }

    // MARK: cache

    private static func size(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }

    private var cacheBox: some View {
        let active = Set(WallpaperController.activeFiles.map { $0.standardizedFileURL.path })
        let info = optimizer.cache
        let unused = info.entries.filter { !active.contains($0.url.standardizedFileURL.path) }
        return GroupBox(label: Text("Optimized cache").font(.headline)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(info.entries.isEmpty ? "Empty" : "\(Self.size(info.bytes)) in \(info.entries.count) file\(info.entries.count == 1 ? "" : "s")")
                        .font(.system(.body, design: .rounded)).bold()
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.open(optimizer.cacheDir) }
                }
                if info.entries.isEmpty {
                    Text("Nothing is cached yet. Videos that are already efficient are played as they are and don't use any space.")
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(info.entries) { e in
                    HStack {
                        Text(e.name).font(.caption).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if active.contains(e.url.standardizedFileURL.path) {
                            Text("in use").font(.caption).foregroundColor(.green)
                        }
                        Text(Self.size(e.bytes)).font(.caption).foregroundColor(.secondary)
                    }
                }
                HStack {
                    Button("Remove unused (\(Self.size(unused.reduce(0) { $0 + $1.bytes })))") {
                        optimizer.clearCache(keeping: Set(WallpaperController.activeFiles))
                    }.disabled(unused.isEmpty)
                    Button("Re-optimize current videos") { WallpaperController.shared?.reoptimizeAll() }
                }
                Text("Files that are playing right now can't be deleted. \"Re-optimize\" encodes them again with the current settings, then removes the old copies.")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(6)
        }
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
}
