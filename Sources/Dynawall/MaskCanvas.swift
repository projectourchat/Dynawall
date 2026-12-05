// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit
import AVFoundation
import Combine

enum MaskGeometry {
    /// Where the video sits inside the canvas, including zoom and pan.
    static func rect(_ bounds: NSRect, _ vs: CGSize, _ zoom: CGFloat, _ pan: CGPoint) -> NSRect {
        guard vs.width > 0, vs.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let fit = min(bounds.width / vs.width, bounds.height / vs.height) * 0.94
        let w = vs.width * fit * zoom, h = vs.height * fit * zoom
        return NSRect(x: bounds.midX - w / 2 + pan.x, y: bounds.midY - h / 2 + pan.y, width: w, height: h)
    }
}

final class PlayerHostView: NSView {
    let playerLayer: AVPlayerLayer

    init(player: AVPlayer) {
        playerLayer = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.isOpaque = false
        playerLayer.videoGravity = .resize
        playerLayer.isOpaque = false
        layer?.addSublayer(playerLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

/// Transparent view on top of the video: draws the mask shapes and handles all mouse / trackpad input.
final class OverlayView: NSView {
    let model: MaskModel
    var rectProvider: () -> NSRect = { .zero }
    private var hover: NSPoint?

    private enum Drag {
        case none
        case pan(start: NSPoint, pan0: CGPoint)
        case vertex(id: UUID, vi: Int, ki: Int?)
        case shape(id: UUID, ki: Int?, base: [Pt], start: Pt)
    }
    private var drag: Drag = .none

    init(model: MaskModel) {
        self.model = model
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    private var dropHighlight = false { didSet { needsDisplay = true } }
    private var dragPushedUndo = false

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: coordinates

    private func viewPoint(_ p: Pt, _ r: NSRect) -> NSPoint {
        NSPoint(x: r.minX + CGFloat(p.x) * r.width, y: r.maxY - CGFloat(p.y) * r.height)
    }
    private func toPt(_ v: NSPoint) -> Pt {
        let r = rectProvider()
        guard r.width > 0, r.height > 0 else { return Pt(x: 0, y: 0) }
        let x = Double((v.x - r.minX) / r.width), y = Double((r.maxY - v.y) / r.height)
        return Pt(x: min(1.5, max(-0.5, x)), y: min(1.5, max(-0.5, y)))
    }
    private func dist(_ a: NSPoint, _ b: NSPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func segmentDistance(_ p: NSPoint, _ a: NSPoint, _ b: NSPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        if len2 == 0 { return dist(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return dist(p, NSPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    private func contains(_ poly: [NSPoint], _ p: NSPoint) -> Bool {
        guard poly.count >= 3 else { return false }
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        let r = rectProvider()
        let t = model.currentTime
        for s in model.shapes {
            let pts = s.points(at: t)
            guard !pts.isEmpty else { continue }
            let vp = pts.map { viewPoint($0, r) }
            let drawing = s.id == model.drawingID
            let selected = s.id == model.selectedID
            let color: NSColor = s.subtract ? .systemRed : .systemGreen

            let path = NSBezierPath()
            path.move(to: vp[0])
            for q in vp.dropFirst() { path.line(to: q) }
            if !drawing && vp.count >= 3 {
                path.close()
                color.withAlphaComponent(selected ? 0.20 : 0.10).setFill()
                path.fill()
            }
            color.setStroke()
            path.lineWidth = selected ? 2 : 1.2
            path.stroke()

            if selected || drawing {
                let hasKey = s.keys.contains { abs($0.t - t) < 0.02 }
                for q in vp {
                    let h = NSRect(x: q.x - 4, y: q.y - 4, width: 8, height: 8)
                    (hasKey ? NSColor.systemYellow : NSColor.white).setFill()
                    NSBezierPath.fill(h)
                    color.setStroke()
                    NSBezierPath.stroke(h)
                }
            }
        }
        if let id = model.drawingID, let s = model.shapes.first(where: { $0.id == id }),
           let first = s.points(at: t).first, s.points(at: t).count >= 3, let h = hover,
           dist(viewPoint(first, r), h) < 10 {
            // hovering the start point: it will close the shape
            let c = viewPoint(first, r)
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
            ring.lineWidth = 2
            NSColor.systemYellow.setStroke()
            ring.stroke()
        }
        if let id = model.drawingID, let s = model.shapes.first(where: { $0.id == id }),
           let last = s.points(at: t).last, let h = hover {
            let b = NSBezierPath()
            b.move(to: viewPoint(last, r))
            b.line(to: h)
            b.setLineDash([4, 3], count: 2, phase: 0)
            NSColor.white.setStroke()
            b.stroke()
        }
        if dropHighlight {
            let o = NSBezierPath(rect: bounds.insetBy(dx: 3, dy: 3))
            o.lineWidth = 3
            NSColor.controlAccentColor.setStroke()
            o.stroke()
        }
    }

    // MARK: drag and drop (video or .dymask / .vwmask project)

    private func dropURL(_ info: NSDraggingInfo) -> URL? {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: opts) as? [URL])?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let u = dropURL(sender), ["mp4", "mov", "m4v", "dymask", "vwmask"].contains(u.pathExtension.lowercased())
        else { return [] }
        dropHighlight = true
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropHighlight = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropHighlight = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHighlight = false
        guard let u = dropURL(sender) else { return false }
        return model.handleDrop(u)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        hover = convert(event.locationInWindow, from: nil)
        if model.drawingID != nil { needsDisplay = true }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: model.tool == .hand ? NSCursor.openHand : NSCursor.crosshair)
    }

    // MARK: mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        drag = .none

        if model.tool == .hand || event.modifierFlags.contains(.option) {
            drag = .pan(start: p, pan0: model.viewPan)
            return
        }
        let r = rectProvider()
        let t = model.currentTime

        switch model.tool {
        case .draw:
            if let id = model.drawingID, let s = model.shapes.first(where: { $0.id == id }) {
                let first = s.points(at: t)
                if first.count >= 3 && dist(viewPoint(first[0], r), p) < 10 {
                    // only a click back on the starting point joins the shape
                    model.closeDrawing()
                } else if first.count < 3 && first.count >= 1 && dist(viewPoint(first[0], r), p) < 10 {
                    break   // too few points to close, and no duplicate point on the start
                } else {
                    model.addPoint(toPt(p))
                }
            } else {
                model.newShape(first: toPt(p))
            }
        case .edit:
            // 1. vertices (selected shape first)
            let ordered = model.shapes.sorted { a, _ in a.id == model.selectedID }
            for s in ordered {
                let vp = s.points(at: t).map { viewPoint($0, r) }
                for (i, q) in vp.enumerated() where dist(q, p) < 9 {
                    model.selectedID = s.id
                    if event.modifierFlags.contains(.shift) {
                        model.deleteVertex(shape: s.id, index: i)
                    } else {
                        drag = .vertex(id: s.id, vi: i, ki: nil)
                    }
                    needsDisplay = true
                    return
                }
            }
            // 2. double-click on an edge adds a point
            if event.clickCount >= 2 {
                for s in model.shapes {
                    let vp = s.points(at: t).map { viewPoint($0, r) }
                    guard vp.count >= 3 else { continue }
                    for i in 0..<vp.count where segmentDistance(p, vp[i], vp[(i + 1) % vp.count]) < 6 {
                        model.selectedID = s.id
                        model.insertVertex(shape: s.id, after: i)
                        return
                    }
                }
            }
            // 3. click inside a shape: select it and drag it
            for s in model.shapes.reversed() {
                let pts = s.points(at: t)
                if contains(pts.map { viewPoint($0, r) }, p) {
                    model.selectedID = s.id
                    drag = .shape(id: s.id, ki: nil, base: pts, start: toPt(p))
                    needsDisplay = true
                    return
                }
            }
            model.selectedID = nil
        case .hand:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        hover = p
        switch drag {
        case .none:
            break
        case .pan(let s, let pan0):
            model.viewPan = CGPoint(x: pan0.x + p.x - s.x, y: pan0.y + p.y - s.y)
        case .vertex(let id, let vi, let ki0):
            guard let si = model.indexOf(id) else { return }
            if !dragPushedUndo { model.pushUndo(); dragPushedUndo = true }
            let ki = ki0 ?? model.ensureKey(si)
            drag = .vertex(id: id, vi: vi, ki: ki)
            model.moveVertex(shape: id, index: vi, to: toPt(p), keyIndex: ki)
        case .shape(let id, let ki0, let base, let start):
            guard let si = model.indexOf(id) else { return }
            if !dragPushedUndo { model.pushUndo(); dragPushedUndo = true }
            let ki = ki0 ?? model.ensureKey(si)
            drag = .shape(id: id, ki: ki, base: base, start: start)
            let cur = toPt(p)
            let dx = cur.x - start.x, dy = cur.y - start.y
            model.setPoints(shape: id, keyIndex: ki, pts: base.map { Pt(x: $0.x + dx, y: $0.y + dy) })
        }
    }

    override func mouseUp(with event: NSEvent) { drag = .none; dragPushedUndo = false }

    // MARK: zoom / pan

    private func zoom(by f: CGFloat, at c: NSPoint) {
        let r0 = rectProvider()
        guard r0.width > 0, r0.height > 0 else { return }
        let fx = (c.x - r0.minX) / r0.width, fy = (c.y - r0.minY) / r0.height
        let z2 = min(40, max(0.2, model.viewZoom * f))
        let base = MaskGeometry.rect(bounds, model.videoSize, 1, .zero)
        let w2 = base.width * z2, h2 = base.height * z2
        let minX = c.x - fx * w2, minY = c.y - fy * h2
        model.viewZoom = z2
        model.viewPan = CGPoint(x: minX - (bounds.midX - w2 / 2), y: minY - (bounds.midY - h2 / 2))
    }

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            let base: CGFloat = event.hasPreciseScrollingDeltas ? 1.01 : 1.1
            zoom(by: pow(base, event.scrollingDeltaY), at: p)
        } else {
            model.viewPan = CGPoint(x: model.viewPan.x + event.scrollingDeltaX,
                                    y: model.viewPan.y - event.scrollingDeltaY)
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    // MARK: keys

    /// Cmd shortcuts. Handled here so they work wherever focus is inside the studio window,
    /// but not while a text field is being edited (so copy / paste / undo still work in the file-name box).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, !(window?.firstResponder is NSText) else { return false }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods.contains(.command), !mods.contains(.control), !mods.contains(.option),
              let ch = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let shift = mods.contains(.shift)
        switch ch {
        case "z": shift ? model.redo() : model.undo()
        case "y": model.redo()
        case "c": model.copySelected()
        case "x": model.cutSelected()
        case "v": model.paste()
        case "d": model.duplicateSelected()
        case "o": shift ? model.openProjectPanel() : model.openVideoPanel()
        case "s": model.saveProjectPanel()
        case "=", "+": model.zoomBy(1.25)
        case "-": model.zoomBy(1 / 1.25)
        case "0": model.fitView()
        case "1": model.fitView()
        default: return false
        }
        needsDisplay = true
        return true
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let shift = mods.contains(.shift), opt = mods.contains(.option)
        let hasSel = model.selectedID != nil && model.drawingID == nil

        // Option + arrows nudge the selected shape (Shift = bigger step)
        if opt, hasSel, [123, 124, 125, 126].contains(event.keyCode) {
            let d = shift ? 0.01 : 0.002
            switch event.keyCode {
            case 123: model.nudgeSelected(dx: -d, dy: 0)
            case 124: model.nudgeSelected(dx: d, dy: 0)
            case 125: model.nudgeSelected(dx: 0, dy: d)
            default:  model.nudgeSelected(dx: 0, dy: -d)
            }
            return
        }

        switch event.keyCode {
        case 53: model.cancelDrawing()                              // esc: drop the unfinished shape
        case 51, 117:                                               // delete / forward delete
            if model.drawingID != nil { model.removeLastPoint() } else { model.deleteSelected() }
        case 49: model.togglePlay()                                 // space
        case 123: model.step(shift ? -10 : -1)                      // left arrow
        case 124: model.step(shift ? 10 : 1)                        // right arrow
        case 115: model.seek(model.trimIn)                          // home
        case 119: model.seek(model.trimOut)                         // end
        case 48: model.selectNext(shift ? -1 : 1)                   // tab / shift-tab
        default:
            if mods.isEmpty || mods == .shift, let ch = event.charactersIgnoringModifiers?.lowercased() {
                switch ch {
                case "v": model.tool = .edit                        // select / edit
                case "p", "d": model.tool = .draw                   // pen / draw
                case "h": model.tool = .hand
                case "i": model.trimIn = min(model.currentTime, model.trimOut - 0.1)
                case "o": model.trimOut = max(model.currentTime, model.trimIn + 0.1)
                case "k": model.addKeyHere()
                default: super.keyDown(with: event)
                }
            } else {
                super.keyDown(with: event)
            }
        }
        needsDisplay = true
    }
}

/// Background (checkerboard), player and overlay stacked together.
final class MaskCanvasView: NSView {
    let model: MaskModel
    private let host: PlayerHostView
    private let overlay: OverlayView
    private var bag = Set<AnyCancellable>()
    private var lastState = ""

    init(model: MaskModel) {
        self.model = model
        host = PlayerHostView(player: model.player)
        overlay = OverlayView(model: model)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(host)
        addSubview(overlay)
        overlay.rectProvider = { [weak self] in self?.videoRect() ?? .zero }

        model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &bag)
    }
    required init?(coder: NSCoder) { fatalError() }

    func videoRect() -> NSRect {
        MaskGeometry.rect(bounds, model.videoSize, model.viewZoom, model.viewPan)
    }

    private func refresh() {
        overlay.needsDisplay = true
        let state = "\(model.viewZoom)|\(model.viewPan.x)|\(model.viewPan.y)|\(model.videoSize.width)|\(model.videoSize.height)|\(model.previewBG)"
        if state != lastState {
            lastState = state
            needsLayout = true
            needsDisplay = true
        }
        overlay.window?.invalidateCursorRects(for: overlay)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        host.frame = videoRect()
        overlay.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.10, alpha: 1).setFill()
        NSBezierPath.fill(bounds)
        let r = videoRect()
        let vis = r.intersection(bounds)
        guard !vis.isNull, vis.width > 0, vis.height > 0 else { return }

        switch model.previewBG {
        case "black": NSColor.black.setFill(); NSBezierPath.fill(vis)
        case "white": NSColor.white.setFill(); NSBezierPath.fill(vis)
        case "green": NSColor(calibratedRed: 0, green: 0.78, blue: 0.25, alpha: 1).setFill(); NSBezierPath.fill(vis)
        case "magenta": NSColor(calibratedRed: 1, green: 0, blue: 0.7, alpha: 1).setFill(); NSBezierPath.fill(vis)
        default:
            let s: CGFloat = 12
            let c0 = Int(floor((vis.minX - r.minX) / s)), c1 = Int(ceil((vis.maxX - r.minX) / s))
            let r0 = Int(floor((vis.minY - r.minY) / s)), r1 = Int(ceil((vis.maxY - r.minY) / s))
            for row in r0..<max(r0, r1) {
                for col in c0..<max(c0, c1) {
                    let cell = NSRect(x: r.minX + CGFloat(col) * s, y: r.minY + CGFloat(row) * s, width: s, height: s)
                        .intersection(vis)
                    if cell.isNull { continue }
                    ((row + col) % 2 == 0 ? NSColor(calibratedWhite: 0.30, alpha: 1)
                                          : NSColor(calibratedWhite: 0.20, alpha: 1)).setFill()
                    NSBezierPath.fill(cell)
                }
            }
        }
    }
}

struct MaskCanvas: NSViewRepresentable {
    let model: MaskModel
    func makeNSView(context: Context) -> MaskCanvasView { MaskCanvasView(model: model) }
    func updateNSView(_ nsView: MaskCanvasView, context: Context) {}
}
