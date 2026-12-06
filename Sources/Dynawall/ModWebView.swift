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
    @ObservedObject private var spectrum = AudioSpectrumProvider.shared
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
                GlassBackground(cfg: p)
                    .frame(width: w, height: h)
            }
            nativeContent(inst, CGSize(width: max(1, w - 2 * pad), height: max(1, h - 2 * pad)))
                .frame(width: max(1, w - 2 * pad), height: max(1, h - 2 * pad))
        }
        .frame(width: w, height: h)
        .opacity(inst.opacity)
        .position(x: cx, y: cy)
    }

    @ViewBuilder private func nativeContent(_ inst: ModInstance, _ size: CGSize) -> some View {
        if let modType = NativeModRegistry.shared.lookup(inst.modID) {
            let opts = Dictionary(uniqueKeysWithValues: inst.options.map { ($0.key, $0.value.any) })
            let mediaInfo = nowPlaying.media
            let art: NSImage? = {
                guard let a = nowPlaying.artwork,
                      a.id == mediaInfo?.trackID,
                      a.url.hasPrefix("data:"),
                      let comma = a.url.firstIndex(of: ","),
                      let data = Data(base64Encoded: String(a.url[a.url.index(after: comma)...])) else { return nil }
                return NSImage(data: data)
            }()
            let media: NowPlayingInfo? = mediaInfo.map {
                NowPlayingInfo(
                    title: $0.title,
                    artist: $0.artist,
                    album: $0.album,
                    artwork: art,
                    progress: $0.duration > 0 ? $0.position / $0.duration : nil,
                    duration: $0.duration,
                    isPlaying: $0.playing,
                    position: $0.position
                )
            }
            let lyrics: LyricsSnapshot? = {
                guard let L = lyricsMon.lyrics, !L.lines.isEmpty else { return nil }
                let pos = mediaInfo?.position ?? 0
                var idx = 0
                for (i, line) in L.lines.enumerated() {
                    if line.t <= pos { idx = i } else { break }
                }
                return LyricsSnapshot(
                    lines: L.lines.map(\.text),
                    currentIndex: idx,
                    current: L.lines[idx].text,
                    previous: idx > 0 ? L.lines[idx - 1].text : nil,
                    next: idx + 1 < L.lines.count ? L.lines[idx + 1].text : nil
                )
            }()
            let ctx = ModContext(
                size: size,
                options: opts,
                glass: inst.glass,
                media: media,
                lyrics: lyrics,
                audioLevels: spectrum.levels,
                isPaused: sys.paused
            )
            modType.makeView(context: ctx)
        } else {
            Text(inst.modID)
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.2))
        }
    }
}
