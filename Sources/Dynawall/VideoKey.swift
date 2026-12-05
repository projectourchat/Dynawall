// Dynawall · by Neoblizz7x
import AVFoundation
import CoreImage
import AppKit

/// Helpers for foreground transparency: alpha detection and optional keying
/// (for videos that have no real alpha channel, e.g. a normal MP4 on a black or green background).
enum VideoKey {
    /// true = the video track has an alpha channel, false = it doesn't, nil = no video track.
    static func hasAlpha(_ url: URL) -> Bool? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        for d in track.formatDescriptions {
            let fd = d as! CMFormatDescription
            if let ext = CMFormatDescriptionGetExtension(fd, extensionKey: "ContainsAlphaChannel" as CFString),
               (ext as? NSNumber)?.boolValue == true { return true }
        }
        return false
    }

    /// key: "none" | "black" | "green" | "blue"
    static func makeItem(url: URL, key: String, amount: Double) -> AVPlayerItem {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        guard key != "none" else { return item }

        let cube = Self.cube(key: key, amount: amount)

        let comp = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let src = request.sourceImage
            let out = Self.apply(src, key: key, amount: amount, cube: cube)
            request.finish(with: out.cropped(to: src.extent), context: nil)
        })
        item.videoComposition = comp
        return item
    }

    /// Colour cube for the green / blue chroma keys (nil for the others).
    static func cube(key: String, amount: Double) -> Data? {
        (key == "green" || key == "blue") ? chromaCube(key: key, amount: amount) : nil
    }

    /// The keying filter on its own, so it can run live (makeItem) or be baked into a file (VideoOptimizer).
    static func apply(_ src: CIImage, key: String, amount: Double, cube: Data?) -> CIImage {
        var out = src
        let gain = CGFloat(1 + amount * 7)
        if key == "black" {
            // alpha = brightness * gain, colours unchanged: black becomes transparent
            if let f = CIFilter(name: "CIColorMatrix") {
                f.setValue(src, forKey: kCIInputImageKey)
                f.setValue(CIVector(x: 1, y: 0, z: 0, w: 0), forKey: "inputRVector")
                f.setValue(CIVector(x: 0, y: 1, z: 0, w: 0), forKey: "inputGVector")
                f.setValue(CIVector(x: 0, y: 0, z: 1, w: 0), forKey: "inputBVector")
                f.setValue(CIVector(x: gain / 3, y: gain / 3, z: gain / 3, w: 0), forKey: "inputAVector")
                f.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBiasVector")
                out = f.outputImage ?? src
            }
        } else if let cube = cube, let f = CIFilter(name: "CIColorCube") {
            f.setValue(64, forKey: "inputCubeDimension")
            f.setValue(cube, forKey: "inputCubeData")
            f.setValue(src, forKey: kCIInputImageKey)
            out = f.outputImage ?? src
        }
        return out
    }

    private static var cubeCache: [String: Data] = [:]
    private static let cacheLock = NSLock()

    private static func chromaCube(key: String, amount: Double) -> Data {
        let id = "\(key)-\(Int(amount * 100))"
        cacheLock.lock()
        if let d = cubeCache[id] { cacheLock.unlock(); return d }
        cacheLock.unlock()

        let size = 64
        let center: CGFloat = key == "green" ? 0.33 : 0.62
        let tol = CGFloat(0.06 + amount * 0.20)
        var data = [Float](repeating: 0, count: size * size * size * 4)
        var o = 0
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let rf = CGFloat(r) / CGFloat(size - 1)
                    let gf = CGFloat(g) / CGFloat(size - 1)
                    let bf = CGFloat(b) / CGFloat(size - 1)
                    var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
                    NSColor(red: rf, green: gf, blue: bf, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
                    var d = abs(h - center)
                    d = min(d, 1 - d)
                    var al: CGFloat = 1
                    if s > 0.15 {
                        let t = min(1, max(0, (d - tol) / 0.06))
                        al = t * t * (3 - 2 * t)          // soft edge
                    }
                    data[o] = Float(rf * al); data[o + 1] = Float(gf * al)
                    data[o + 2] = Float(bf * al); data[o + 3] = Float(al)
                    o += 4
                }
            }
        }
        let result = data.withUnsafeBufferPointer { Data(buffer: $0) }
        cacheLock.lock(); cubeCache[id] = result; cacheLock.unlock()
        return result
    }
}
