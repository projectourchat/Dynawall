// Dynawall · by Neoblizz7x
// Native mod layer. The legacy WKWebView mod renderer has been removed.
// All built-in and future mods use the DynawallMod protocol + real system glass.

import SwiftUI
import AppKit
import Combine

struct ModLayerView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var library: ModLibrary
    let layer: ModLayer

    @ObservedObject private var nowPlaying = NowPlayingMonitor.shared
    @ObservedObject private var lyricsMon = LyricsMonitor.shared
    @ObservedObject private var sys = SystemMonitor.shared

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(store.mods.filter { $0.enabled && $0.layer == layer }) { inst in
                    item(inst, geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder private func item(_ inst: ModInstance, _ size: CGSize) -> some View {
        let fill = inst.fill == true
        let g = fill ? nil : inst.glass.flatMap { $0.isOn ? $0 : nil }
        let panel = g.flatMap { $0.panel ? $0 : nil }
        let w = fill ? size.width : CGFloat(inst.w)
        let h = fill ? size.height : CGFloat(inst.h)
        let cx = fill ? size.width / 2 : size.width * CGFloat(inst.x)
        let cy = fill ? size.height / 2 : size.height * CGFloat(inst.y)
        let pad = CGFloat(panel?.padding ?? 0)

        ZStack {
            if let p = panel {
                GlassBackground(cfg: p, preference: inst.glassRenderer ?? library.mod(inst.modID)?.manifest.glassRenderer ?? .inherit)
                    .frame(width: w, height: h)
            }
            nativeContent(inst, CGSize(width: max(1, w - 2 * pad), height: max(1, h - 2 * pad)))
                .frame(width: max(1, w - 2 * pad), height: max(1, h - 2 * pad))
        }
        .frame(width: w, height: h)
        .dyRotated(inst.rot ?? library.mod(inst.modID)?.manifest.rotation)
        .opacity(inst.opacity)
        .position(x: cx, y: cy)
    }

    @ViewBuilder private func nativeContent(_ inst: ModInstance, _ size: CGSize) -> some View {
        if let modType = NativeModRegistry.shared.lookup(inst.modID) {
            let opts = Dictionary(uniqueKeysWithValues: inst.options.map { ($0.key, $0.value.any) })
            let mediaInfo = nowPlaying.media
            // Only the position at a moment in time is published; mods extrapolate from `stamp`
            // (see NowPlayingInfo.position(at:)) so the timeline and lyrics keep moving.
            let stamp = nowPlaying.positionStamp
            let art: NSImage? = mediaInfo.flatMap { m in
                nowPlaying.artwork.flatMap { $0.id == m.trackID ? ArtworkImageCache.image(for: $0) : nil }
            }
            let media: NowPlayingInfo? = mediaInfo.map {
                NowPlayingInfo(
                    title: $0.title,
                    artist: $0.artist,
                    album: $0.album,
                    artwork: art,
                    progress: $0.duration > 0 ? $0.position / $0.duration : nil,
                    duration: $0.duration,
                    isPlaying: $0.playing,
                    position: $0.position,
                    rate: $0.rate,
                    stamp: stamp
                )
            }
            let lyrics: LyricsSnapshot? = {
                guard lyricsMon.enabled else { return nil }
                var snap = LyricsSnapshot(state: lyricsMon.state, offset: lyricsMon.offset)
                if let L = lyricsMon.lyrics, L.trackID == mediaInfo?.trackID, L.synced, !L.lines.isEmpty {
                    snap.synced = true
                    snap.lines = L.lines.map(\.text)
                    snap.times = L.lines.map(\.t)
                }
                return snap
            }()
            // audio levels are observed by the views that draw them (AudioSpectrumProvider), so the whole
            // layer is not redrawn on every audio frame
            let ctx = ModContext(
                size: size,
                options: opts,
                glass: inst.glass,
                media: media,
                lyrics: lyrics,
                audioLevels: nil,
                isPaused: sys.paused
            )
            modType.makeView(context: ctx)
        } else if let mod = library.mod(inst.modID), mod.isScene {
            // .dymod scene mod: JSON scene + JavaScript, drawn natively (see ScriptedModHost / ModScene)
            ScriptedModView(mod: mod, instanceID: inst.id, size: size,
                            options: Dictionary(uniqueKeysWithValues: inst.options.map { ($0.key, $0.value.any) }),
                            glass: inst.glass ?? mod.manifest.glass,
                            glow: inst.glow ?? mod.manifest.glow,
                            glassRendererPreference: inst.glassRenderer ?? mod.manifest.glassRenderer ?? .inherit)
                .id(inst.id.uuidString + "-" + String(mod.stamp))
        } else {
            Text(library.mod(inst.modID) == nil ? "Missing mod: " + inst.modID : "Old HTML mod (not supported): " + inst.modID)
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.2))
        }
    }
}

/// Decoding the cover from its data: URL is slow; do it once per track, not on every redraw.
enum ArtworkImageCache {
    private static var cachedID: String?
    private static var cachedImage: NSImage?

    static func image(for a: MediaArtwork) -> NSImage? {
        if a.id == cachedID, let img = cachedImage { return img }
        guard a.url.hasPrefix("data:"), let comma = a.url.firstIndex(of: ","),
              let data = Data(base64Encoded: String(a.url[a.url.index(after: comma)...])),
              let img = NSImage(data: data) else { return nil }
        cachedID = a.id
        cachedImage = img
        return img
    }
}
