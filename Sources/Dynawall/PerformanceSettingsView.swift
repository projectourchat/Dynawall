// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct PerformanceSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var optimizer = VideoOptimizer.shared
    @ObservedObject private var glassManager = GlassRendererManager.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                glassRenderingBox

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
                        jobRow("back", name: "Background")
                        ForEach(Array(store.fronts.enumerated()), id: \.element.id) { i, l in
                            jobRow(WallpaperController.role(for: l.id), name: "Foreground \(i + 1)")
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
                        Picker("Mod glow (Deep Glow)", selection: $store.perf.glowQuality) {
                            Text("Off").tag("off")
                            Text("Efficient (half resolution)").tag("efficient")
                            Text("Balanced").tag("balanced")
                            Text("Crisp").tag("crisp")
                        }
                        Toggle("Glow follows fast motion (no trailing halo)", isOn: $store.perf.glowFollow)
                        Text("A GPU bloom some mods ask for. It only runs when the mod's picture changes, never while it is still. Off ignores every mod's glow.")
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
                    }.padding(6)
                }
            }.padding(20)
        }
        .onAppear { optimizer.refreshCache() }
    }

    // MARK: Glass Rendering

    private var glassRenderingBox: some View {
        GroupBox(label: Text("Glass Rendering").font(.headline)) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Enable glass globally", isOn: $store.glass.enabled)
                    .help("When off, no glass is rendered for any mod or widget.")

                if store.glass.enabled {
                    Picker("Renderer", selection: $store.glass.renderer) {
                        Text(GlassRendererType.system.title).tag(GlassRendererType.system)
                        Text(GlassRendererType.liquid.title).tag(GlassRendererType.liquid)
                        Text(GlassRendererType.automatic.title).tag(GlassRendererType.automatic)
                    }
                    .pickerStyle(SegmentedPickerStyle())

                    // Honest status line
                    glassStatusLine

                    Picker("Quality", selection: $store.glass.quality) {
                        ForEach(GlassQuality.allCases) { q in
                            Text(q.title).tag(q)
                        }
                    }

                    DisclosureGroup("Effects (Liquid Engine)") {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Refraction", isOn: $store.glass.enableRefraction)
                            Toggle("Dynamic lighting", isOn: $store.glass.enableDynamicLighting)
                            Toggle("Chromatic dispersion", isOn: $store.glass.enableChromaticDispersion)
                            Toggle("Fluid distortion", isOn: $store.glass.enableFluidDistortion)
                            Toggle("Caustics", isOn: $store.glass.enableCaustics)
                            Toggle("Edge highlights", isOn: $store.glass.enableEdgeHighlights)
                            Text("These toggles apply only when the Liquid Engine is active. The system backend uses native macOS materials.")
                                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 4)
                    }

                    DisclosureGroup("Performance limits") {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Adaptive quality", isOn: $store.glass.enableAdaptiveQuality)
                            Toggle("Automatic fallback to system glass", isOn: $store.glass.enableAutomaticFallback)
                            Toggle("Pause / reduce when wallpaper is hidden", isOn: $store.glass.pauseWhenHidden)
                            HStack {
                                Text("Max active surfaces")
                                Spacer()
                                Stepper("\(store.glass.maxActiveSurfaces)", value: $store.glass.maxActiveSurfaces, in: 1...16)
                            }
                            HStack {
                                Text("Max render scale")
                                Slider(value: $store.glass.maxRenderScale, in: 0.5...1.0, step: 0.05)
                                Text(String(format: "%.0f%%", store.glass.maxRenderScale * 100))
                                    .frame(width: 40, alignment: .trailing)
                                    .foregroundColor(.secondary)
                            }
                            HStack {
                                Text("GPU time budget")
                                Slider(value: $store.glass.gpuTimeBudgetMs, in: 1...12, step: 0.5)
                                Text(String(format: "%.1f ms", store.glass.gpuTimeBudgetMs))
                                    .frame(width: 52, alignment: .trailing)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.top, 4)
                    }

                    HStack {
                        Button("Reset glass settings") {
                            store.glass = GlassSettings.default
                        }
                        Spacer()
                    }
                }
            }.padding(6)
        }
    }

    @ViewBuilder
    private var glassStatusLine: some View {
        let active = glassManager.activeType
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(statusText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if let reason = glassManager.lastFallbackReason {
                Text(reason)
                    .font(.caption2)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !glassManager.liquidSupported {
                Text("Liquid Engine is not available on this Mac (Metal init or shaders failed). System Frosted Glass is used instead.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if store.glass.renderer == .liquid || store.glass.renderer == .automatic {
                if let caps = LiquidGlassEngine.shared?.capabilities {
                    Text("Liquid Engine ready · \(caps.featureSetDescription) · up to \(caps.recommendedMaxSurfaces) surfaces")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var statusColor: Color {
        switch glassManager.activeType {
        case .system: return .green
        case .liquid: return .blue
        case .none:   return .gray
        case .automatic: return glassManager.liquidSupported ? .blue : .green
        }
    }

    private var statusText: String {
        switch glassManager.activeType {
        case .system: return "Active: System Frosted Glass (NSVisualEffectView)"
        case .liquid: return "Active: Dynawall Liquid Engine"
        case .none:   return "Glass disabled"
        case .automatic:
            return glassManager.liquidSupported
                ? "Active: Automatic → Liquid Engine"
                : "Active: Automatic → System"
        }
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

    @ViewBuilder private func jobRow(_ role: String, name: String) -> some View {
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
