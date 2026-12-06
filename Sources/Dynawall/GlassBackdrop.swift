// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

/// Why this exists: a live blur (NSVisualEffectView) makes WindowServer re-blur the area behind it for every frame of the
/// wallpaper video, for every glass widget. On an Intel GPU that is a large, constant cost, and it is what makes the
/// rest of the UI stutter. Instead, a small blurred snapshot of the wallpaper is taken every few seconds (Settings >
/// Performance) and the glass shows the matching part of it. The look is the same, the per-frame cost is zero.
final class BackdropModel: ObservableObject {
    @Published private(set) var version = 0
    private(set) var screenSize = CGSize.zero
    private var images: [Int: NSImage] = [:]
    private var wanted = Set<Int>()
    private var busy = false
    private var timer: Timer?
    private weak var window: WallpaperWindow?

    func attach(_ w: WallpaperWindow) {
        window = w
        screenSize = w.screenRef.frame.size
        restartTimer()
    }

    func restartTimer() {
        timer?.invalidate()
        let secs = max(1.5, SettingsStore.shared.perf.glassFeedSeconds)
        let t = Timer(timeInterval: secs, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = secs * 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit { timer?.invalidate() }

    /// The snapshot for a blur strength (0...1), snapped to five levels.
    func image(blur: Double) -> NSImage? {
        let l = Int((max(0, min(1, blur)) * 4).rounded())
        if !wanted.contains(l) {
            wanted.insert(l)
            DispatchQueue.main.async { [weak self] in self?.refresh(force: true) }
        }
        return images[l] ?? images.values.first
    }

    /// Call when the video changes so the glass doesn't show the old frame for a few seconds.
    func invalidate() {
        DispatchQueue.main.async { [weak self] in self?.refresh(force: true) }
    }

    func refresh(force: Bool = false) {
        guard !busy, !wanted.isEmpty, let w = window, let url = w.back.currentURL else { return }
        if !force && SystemMonitor.shared.paused { return }
        busy = true
        let secs = w.back.currentSeconds
        let size = screenSize
        BackdropRenderer.shared.renderImages(url: url, secs: secs, screen: size, levels: wanted) { [weak self] result in
            guard let self = self else { return }
            self.busy = false
            guard !result.isEmpty else { return }
            for (l, cg) in result { self.images[l] = NSImage(cgImage: cg, size: size) }
            self.version += 1
        }
    }
}

/// The blur behind glass: the cheap snapshot by default, a live blur if Settings > Performance asks for it.
struct GlassBlur: View {
    let dark: Bool
    let blur: Double
    var backdrop: BackdropModel?

    var body: some View {
        if let b = backdrop, !SettingsStore.shared.perf.glassLive {
            BackdropFill(blur: blur, dark: dark, model: b)
        } else {
            EffectBlur(dark: dark, strength: blur)
        }
    }
}

struct BackdropFill: View {
    let blur: Double
    let dark: Bool
    @ObservedObject var model: BackdropModel

    var body: some View {
        GeometryReader { geo in
            let f = geo.frame(in: .global)
            ZStack(alignment: .topLeading) {
                if let img = model.image(blur: blur) {
                    Image(nsImage: img)
                        .resizable()
                        .frame(width: model.screenSize.width, height: model.screenSize.height)
                        .offset(x: -f.minX, y: -f.minY)
                } else {
                    Color.gray.opacity(0.35)
                }
                if dark { Color.black.opacity(0.18) }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
        }
    }
}
