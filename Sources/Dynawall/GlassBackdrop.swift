// Dynawall · by Neoblizz7x
// Native macOS 14+ (Sonoma / Sequoia) frosted-glass pipeline.
// Uses NSVisualEffectView → WindowServer single-pass backdrop blur
// (downsample + Gaussian + tint). No custom CI filters, no periodic
// snapshots. GPU-accelerated, system-cached.

import SwiftUI
import AppKit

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

/// Public blur view used by GlassGlyphs / GlassBackground / native mods.
/// Always uses the native WindowServer path.
struct GlassBlur: View {
    let dark: Bool
    let blur: Double
    var style: GlassStyle = .frosted

    var body: some View {
        EffectBlur(dark: dark, strength: blur, style: style)
    }
}
