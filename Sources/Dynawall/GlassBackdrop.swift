// Dynawall · by Neoblizz7x
// Native macOS 14+ (Sonoma / Sequoia) frosted-glass pipeline.
// Uses NSVisualEffectView → WindowServer single-pass backdrop blur
// (downsample + Gaussian + tint). No custom CI filters, no periodic
// snapshots for native widgets. GPU-accelerated, system-cached.

import SwiftUI
import AppKit

/// Shared model kept only so web mods can still receive a blurred wallpaper
/// image (WKWebView cannot sample the desktop). Native widgets ignore it.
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
        // Native glass no longer needs a feed; keep a slow timer only for mods.
        restartTimer()
    }

    func restartTimer() {
        timer?.invalidate()
        // Mods still use the snapshot path; keep a conservative interval.
        let secs = max(2.0, SettingsStore.shared.perf.glassFeedSeconds)
        let t = Timer(timeInterval: secs, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = secs * 0.4
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit { timer?.invalidate() }

    func image(blur: Double) -> NSImage? {
        let l = Int((max(0, min(1, blur)) * 4).rounded())
        if !wanted.contains(l) {
            wanted.insert(l)
            DispatchQueue.main.async { [weak self] in self?.refresh(force: true) }
        }
        return images[l] ?? images.values.first
    }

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

/// Native system frosted glass. WindowServer does the heavy lifting:
/// samples the content behind the layer, downsamples, applies a
/// hardware-accelerated blur + vibrancy tint, and composites.
/// Works on macOS 14 Sonoma through latest Sequoia / later.
struct EffectBlur: NSViewRepresentable {
    var dark: Bool
    var strength: Double          // 0…1, mapped to material + alpha
    var style: GlassStyle = .frosted

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .withinWindow   // wallpaper lives in the same window
        v.state = .active                 // force active even when the desktop window is not key
        v.wantsLayer = true
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        // Map style → system material (Sonoma+ materials give the best look)
        switch style {
        case .off:
            v.material = .windowBackground
            v.isEmphasized = false
        case .frosted:
            v.material = dark ? .hudWindow : .popover
            v.isEmphasized = true
        case .bright:
            v.material = .headerView
            v.isEmphasized = true
        case .liquid:
            // Closest to the modern “Liquid Glass” / ultra-thin vibrancy
            v.material = .fullScreenUI
            v.isEmphasized = true
        }

        v.appearance = NSAppearance(named: dark ? .vibrantDark : .aqua)
        // Strength fades the effect; system still owns the blur quality.
        v.alphaValue = CGFloat(max(0.15, min(1, strength)))
    }
}

/// Public blur view used by GlassGlyphs / GlassBackground.
/// Always prefers the native WindowServer path. The optional BackdropModel
/// is retained only for API compatibility with mod layers; it is ignored here.
struct GlassBlur: View {
    let dark: Bool
    let blur: Double
    var style: GlassStyle = .frosted
    var backdrop: BackdropModel? = nil   // ignored for native widgets

    var body: some View {
        EffectBlur(dark: dark, strength: blur, style: style)
    }
}
