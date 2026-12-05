// Dynawall · by Neoblizz7x
import Foundation
import CoreImage
import CoreGraphics
import Vision
import AppKit

/// Point in video space: x 0...1 left to right, y 0...1 top to bottom.
struct Pt: Codable, Equatable { var x: Double; var y: Double }

struct MaskKey: Codable, Equatable {
    var t: Double
    var pts: [Pt]
}

struct MaskShape: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var subtract: Bool
    var keys: [MaskKey]

    /// Polygon at time t: linear interpolation between keyframes.
    func points(at t: Double) -> [Pt] {
        guard let first = keys.first, let last = keys.last else { return [] }
        if keys.count == 1 || t <= first.t { return first.pts }
        if t >= last.t { return last.pts }
        var i = 0
        while i + 1 < keys.count && keys[i + 1].t < t { i += 1 }
        let a = keys[i], b = keys[i + 1]
        guard a.pts.count == b.pts.count else { return a.pts }
        let span = b.t - a.t
        let f = span > 0 ? (t - a.t) / span : 0
        var out: [Pt] = []
        out.reserveCapacity(a.pts.count)
        for k in 0..<a.pts.count {
            out.append(Pt(x: a.pts[k].x + (b.pts[k].x - a.pts[k].x) * f,
                          y: a.pts[k].y + (b.pts[k].y - a.pts[k].y) * f))
        }
        return out
    }
}

struct MaskSnapshot {
    var shapes: [MaskShape] = []
    var auto: String = "off"          // off | person | subject
    var feather: Double = 1.5
    var expand: Double = 0
    var invert = false
    var matte = false
}

/// Thread-safe holder so the video composition (background thread) can read the latest settings.
final class SnapshotBox {
    private let lock = NSLock()
    private var value = MaskSnapshot()
    func get() -> MaskSnapshot { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: MaskSnapshot) { lock.lock(); value = v; lock.unlock() }
}

enum MaskProcessor {
    private static let graySpace = CGColorSpaceCreateDeviceGray()

    /// Returns the frame with the mask applied as alpha (or the matte itself if snap.matte).
    static func process(_ src: CIImage, time: Double, snap: MaskSnapshot, accurate: Bool) -> CIImage {
        let extent = src.extent
        let adds = snap.shapes.filter { !$0.subtract && !$0.keys.isEmpty }
        let subs = snap.shapes.filter { $0.subtract && !$0.keys.isEmpty }
        let useAuto = snap.auto != "off"
        let white = CIImage(color: CIColor.white).cropped(to: extent)
        let black = CIImage(color: CIColor.black).cropped(to: extent)

        if !useAuto && adds.isEmpty && subs.isEmpty && !snap.invert {
            return snap.matte ? white : src
        }

        var mask: CIImage
        if useAuto {
            mask = autoMask(src, mode: snap.auto, accurate: accurate) ?? black
        } else {
            mask = adds.isEmpty ? white : black
        }

        if !adds.isEmpty, let p = polyMask(adds, time, extent) {
            mask = p.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        }
        if !subs.isEmpty, let p = polyMask(subs, time, extent) {
            let inv = p.applyingFilter("CIColorInvert")
            mask = mask.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: inv])
        }
        if abs(snap.expand) >= 0.5 {
            let name = snap.expand > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum"
            mask = mask.clampedToExtent()
                .applyingFilter(name, parameters: [kCIInputRadiusKey: abs(snap.expand)])
                .cropped(to: extent)
        }
        if snap.feather >= 0.3 {
            mask = mask.clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: snap.feather])
                .cropped(to: extent)
        }
        if snap.invert { mask = mask.applyingFilter("CIColorInvert") }
        if snap.matte { return mask }

        let clear = CIImage(color: CIColor.clear).cropped(to: extent)
        return src.applyingFilter("CIBlendWithMask",
                                  parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask])
    }

    // MARK: - Vision

    private static func autoMask(_ src: CIImage, mode: String, accurate: Bool) -> CIImage? {
        let extent = src.extent
        let handler = VNImageRequestHandler(ciImage: src, options: [:])
        do {
            if mode == "subject" {
                if #available(macOS 14.0, *) {
                    let req = VNGenerateForegroundInstanceMaskRequest()
                    try handler.perform([req])
                    guard let obs = req.results?.first else { return nil }
                    let pb = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
                    return CIImage(cvPixelBuffer: pb, options: [CIImageOption.colorSpace: NSNull()])
                        .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
                        .cropped(to: extent)
                }
                return nil
            }
            if #available(macOS 12.0, *) {
                let req = VNGeneratePersonSegmentationRequest()
                req.qualityLevel = accurate ? .accurate : .balanced
                req.outputPixelFormat = kCVPixelFormatType_OneComponent8
                try handler.perform([req])
                guard let obs = req.results?.first else { return nil }
                var m = CIImage(cvPixelBuffer: obs.pixelBuffer, options: [CIImageOption.colorSpace: NSNull()])
                m = m.transformed(by: CGAffineTransform(scaleX: extent.width / m.extent.width,
                                                        y: extent.height / m.extent.height))
                return m.transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
                    .cropped(to: extent)
            }
        } catch {
            return nil
        }
        return nil
    }

    // MARK: - Polygons

    private static func polyMask(_ shapes: [MaskShape], _ t: Double, _ extent: CGRect) -> CIImage? {
        let w = Int(extent.width), h = Int(extent.height)
        guard w > 1, h > 1,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1)
        let fw = Double(w), fh = Double(h)
        for s in shapes {
            let pts = s.points(at: t)
            guard pts.count >= 3 else { continue }
            ctx.beginPath()
            ctx.move(to: CGPoint(x: pts[0].x * fw, y: (1 - pts[0].y) * fh))
            for p in pts.dropFirst() { ctx.addLine(to: CGPoint(x: p.x * fw, y: (1 - p.y) * fh)) }
            ctx.closePath()
            ctx.fillPath()
        }
        guard let img = ctx.makeImage() else { return nil }
        return CIImage(cgImage: img, options: [CIImageOption.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }
}
