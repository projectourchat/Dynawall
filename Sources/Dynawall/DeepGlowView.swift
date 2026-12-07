// Dynawall · by Neoblizz7x
// Deep Glow, view side. A glowing scene node gets a GlowOverlay: a transparent CAMetalLayer view, a little bigger than
// the node (room for the halo), drawn above it. It only does work when the node actually changed:
//   1. the node's crisp look is rasterised once into a reused bitmap (SwiftUI ImageRenderer, 1 pixel per point x quality),
//   2. uploaded, bloomed on the GPU (DeepGlowMetal.swift), presented.
// Unchanged node = nothing runs at all. Changes are limited to Settings > Performance > "Mod animation speed".

import SwiftUI
import AppKit
import Metal
import QuartzCore

// MARK: - The Metal view

final class GlowMetalView: NSView {
    private var targets: GlowTargets?
    private var glow = ModGlow()
    private var nodeSize = CGSize.zero
    private var signature = ""
    private var source: (() -> AnyView)?

    private var dirty = false
    private var scheduled = false
    private var gpuBusy = false
    private var lastRender: CFTimeInterval = 0

    override var isOpaque: Bool { false }
    override func makeBackingLayer() -> CALayer { CAMetalLayer() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // never takes clicks

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        if let ml = layer as? CAMetalLayer {
            ml.device = DeepGlowEngine.shared?.device
            ml.pixelFormat = .bgra8Unorm
            ml.framebufferOnly = true
            ml.isOpaque = false
            ml.maximumDrawableCount = 2
            ml.presentsWithTransaction = false
            ml.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Called by SwiftUI on every update. Cheap when nothing changed.
    func update(glow: ModGlow, nodeSize: CGSize, signature: String, source: @escaping () -> AnyView) {
        self.source = source
        let changed = signature != self.signature || glow != self.glow || nodeSize != self.nodeSize
        self.glow = glow
        self.nodeSize = nodeSize
        guard changed else { return }
        self.signature = signature
        dirty = true
        schedule()
    }

    private func schedule(after extra: Double = 0) {
        guard !scheduled else { return }
        scheduled = true
        let gap = 1.0 / max(5.0, SettingsStore.shared.perf.modFPS)
        let wait = max(extra, lastRender + gap - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, wait)) { [weak self] in self?.renderNow() }
    }

    private func renderNow() {
        scheduled = false
        guard dirty, let engine = DeepGlowEngine.shared, let make = source, let ml = layer as? CAMetalLayer else { return }
        let quality = SettingsStore.shared.perf.glowQuality
        guard quality != "off", glow.isOn, nodeSize.width > 0, nodeSize.height > 0 else { return }
        // The previous frame may still be reading the texture we are about to overwrite: wait a moment.
        if gpuBusy { schedule(after: 0.004); return }

        // Size in points = node + room for the halo. Pixels = points x quality, capped so a full-screen mod stays cheap.
        let m = glow.margin()
        let totalW = nodeSize.width + 2 * m.width
        let totalH = nodeSize.height + 2 * m.height
        let q = min(GlowQuality.scale(quality), 1024.0 / Double(max(totalW, totalH)))
        let pw = max(8, Int((Double(totalW) * q).rounded()))
        let ph = max(8, Int((Double(totalH) * q).rounded()))

        if targets == nil || targets!.width != pw || targets!.height != ph {
            targets = engine.makeTargets(width: pw, height: ph)
        }
        guard let t = targets else { return }
        // The drawable is exactly the working size; Core Animation scales it to the view (bilinear, which suits a halo).
        let wantSize = CGSize(width: pw, height: ph)
        if ml.drawableSize != wantSize { ml.drawableSize = wantSize }

        // 1. capture the crisp node into the reused bitmap
        t.clear()
        let content = make()
            .frame(width: nodeSize.width, height: nodeSize.height)
            .frame(width: totalW, height: totalH)
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: totalW, height: totalH)
        let sx = CGFloat(pw) / totalW, sy = CGFloat(ph) / totalH
        renderer.render { _, draw in
            t.context.saveGState()
            t.context.scaleBy(x: sx, y: sy)
            draw(t.context)
            t.context.restoreGState()
        }
        t.upload()

        // 2. bloom on the GPU. Radius is in points, so a Retina screen looks the same as a 1x one.
        let plan = glow.plan(pixelsPerPoint: Double(pw) / Double(totalW), width: pw, height: ph)
        guard let drawable = ml.nextDrawable() else { dirty = true; schedule(after: 0.016); return }
        gpuBusy = true
        dirty = false
        lastRender = CACurrentMediaTime()
        engine.encode(t, levels: plan.levels, uniforms: plan.uniforms, drawable: drawable) { [weak self] in
            DispatchQueue.main.async { self?.gpuBusy = false }
        }
    }
}

// MARK: - SwiftUI bridge

struct DeepGlowHost: NSViewRepresentable {
    let glow: ModGlow
    let nodeSize: CGSize
    let signature: String
    let source: () -> AnyView

    func makeNSView(context: Context) -> GlowMetalView { GlowMetalView(frame: .zero) }

    func updateNSView(_ view: GlowMetalView, context: Context) {
        view.update(glow: glow, nodeSize: nodeSize, signature: signature, source: source)
    }
}

/// Put on a node with `.overlay(...)`: takes the node's size, grows by the halo margin on every side, ignores clicks.
struct GlowOverlay: View {
    let glow: ModGlow
    let signature: String
    let source: () -> AnyView

    var body: some View {
        GeometryReader { geo in
            let m = glow.margin()
            DeepGlowHost(glow: glow, nodeSize: geo.size, signature: signature, source: source)
                .frame(width: geo.size.width + 2 * m.width, height: geo.size.height + 2 * m.height)
                .offset(x: -m.width, y: -m.height)
        }
        .allowsHitTesting(false)
    }
}
