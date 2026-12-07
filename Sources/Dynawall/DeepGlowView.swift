// Dynawall · by Neoblizz7x
// Deep Glow, view side. A glowing scene node gets a GlowOverlay: a transparent CAMetalLayer view, a little bigger than
// the node (room for the halo), drawn above it. It only does work when the node actually changed:
//   1. the node's crisp look is rasterised once into a reused bitmap (SwiftUI ImageRenderer, 1 pixel per point x quality),
//   2. uploaded, bloomed on the GPU (DeepGlowMetal.swift), presented.
// Unchanged node = nothing runs at all. A changed node is redone in the same pass SwiftUI updates it (Settings >
// Performance > "Glow follows fast motion"), so the halo never trails behind it.

import SwiftUI
import AppKit
import Metal
import QuartzCore

// MARK: - The Metal view

final class GlowMetalView: NSView {
    /// Two sets of GPU targets, used in turn: the next frame can be captured and uploaded while the GPU is still
    /// reading the previous one, so a fast-changing node never has to skip a frame (the cause of the trailing halo).
    private var pool: [GlowTargets] = []
    private var poolIndex = 0
    private var glow = ModGlow()
    private var nodeSize = CGSize.zero
    private var signature = ""
    private var source: (() -> AnyView)?

    private var dirty = false
    private var scheduled = false
    private var rendering = false
    private var inFlight = 0
    /// How long the last capture + encode took on the main thread. Decides how soon the next one may start, so the glow
    /// follows the node as fast as it can without ever taking more than about half of the main thread.
    private var lastCost: CFTimeInterval = 0.002
    private var lastRender: CFTimeInterval = 0
    private var poolSize = (w: 0, h: 0)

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
            ml.maximumDrawableCount = 3            // 2 could run dry while one frame is on screen and one in flight
            ml.allowsNextDrawableTimeout = false   // never block the main thread waiting for a drawable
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
        // Follow mode: draw the halo right now, in the same pass in which SwiftUI updates the crisp node, and present
        // both in one Core Animation transaction. They cannot drift apart, however fast the node moves. If the last
        // frame was expensive or the GPU is still busy with two frames, fall back to "as soon as possible".
        if SettingsStore.shared.perf.glowFollow, !rendering, inFlight < 2, lastCost < 0.008 {
            renderNow(sync: true)
        } else {
            schedule()
        }
    }

    private func schedule(minWait: CFTimeInterval = 0) {
        guard !scheduled else { return }
        scheduled = true
        let wait: CFTimeInterval
        if SettingsStore.shared.perf.glowFollow {
            wait = max(0, lastRender + max(0.003, lastCost) - CACurrentMediaTime())
        } else {
            // calm mode: at most as often as the mod animation speed
            wait = max(0, lastRender + 1.0 / max(5.0, SettingsStore.shared.perf.modFPS) - CACurrentMediaTime())
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(minWait, wait)) { [weak self] in
            guard let self = self else { return }
            self.scheduled = false
            self.renderNow(sync: false)
        }
    }

    private func targetsFor(width pw: Int, height ph: Int, engine: DeepGlowEngine) -> GlowTargets? {
        if poolSize.w != pw || poolSize.h != ph || pool.count != 2 {
            guard let a = engine.makeTargets(width: pw, height: ph), let b = engine.makeTargets(width: pw, height: ph) else { return nil }
            pool = [a, b]
            poolIndex = 0
            poolSize = (pw, ph)
        }
        poolIndex = (poolIndex + 1) % 2
        return pool[poolIndex]
    }

    private func renderNow(sync: Bool) {
        guard dirty, !rendering, let engine = DeepGlowEngine.shared, let make = source, let ml = layer as? CAMetalLayer else { return }
        let quality = SettingsStore.shared.perf.glowQuality
        guard quality != "off", glow.isOn, nodeSize.width > 0, nodeSize.height > 0 else { return }
        // Both target sets busy: the GPU finishing a frame calls us again (see the completion below), nothing is lost.
        if inFlight >= 2 { return }
        rendering = true
        defer { rendering = false }
        let started = CACurrentMediaTime()

        // Size in points = node + room for the halo. Pixels = points x quality, capped so a full-screen mod stays cheap.
        let m = glow.margin()
        let totalW = nodeSize.width + 2 * m.width
        let totalH = nodeSize.height + 2 * m.height
        let q = min(GlowQuality.scale(quality), 1024.0 / Double(max(totalW, totalH)))
        let pw = max(8, Int((Double(totalW) * q).rounded()))
        let ph = max(8, Int((Double(totalH) * q).rounded()))

        guard let t = targetsFor(width: pw, height: ph, engine: engine) else { return }
        // The drawable is exactly the working size; Core Animation scales it to the view (bilinear, which suits a halo).
        let wantSize = CGSize(width: pw, height: ph)
        if ml.drawableSize != wantSize { ml.drawableSize = wantSize }
        guard let drawable = ml.nextDrawable() else {
            // none free right now (never blocks): try again very soon, the latest state is still pending
            schedule(minWait: 0.004)
            return
        }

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
        ml.presentsWithTransaction = sync
        inFlight += 1
        dirty = false
        engine.encode(t, levels: plan.levels, uniforms: plan.uniforms, drawable: drawable, sync: sync) { [weak self] in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.inFlight = max(0, self.inFlight - 1)
                if self.dirty { self.schedule() }   // something changed while the GPU was busy: draw the newest state now
            }
        }
        lastRender = CACurrentMediaTime()
        // smoothed, so one slow frame does not switch follow mode off for long
        lastCost = lastCost * 0.7 + (lastRender - started) * 0.3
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
