// Dynawall · by Neoblizz7x
import AVFoundation
import AppKit
import CoreImage
import VideoToolbox
import Combine

/// User-tunable performance options (saved with the other settings). Every key is optional when loading, so
/// settings saved by an older version still load.
struct PerfSettings: Codable, Equatable {
    /// "efficient" (cap 1080p) | "balanced" (cap 1440p) | "crisp" (cap 4K). Always limited to the screen's own pixels.
    var quality = "balanced"
    /// "auto" (H.264, the one every Intel Mac decodes in hardware) | "hevc" (smaller, needs hardware HEVC) | "h264"
    var codec = "auto"
    var pauseWhenCovered = true
    var pauseOnBattery = false
    var pauseInLowPower = true
    /// How often the menu bar tint follows the wallpaper. 0 = off.
    var tintSyncSeconds: Double = 5
    /// How often web-mod glass backdrops (snapshot of the wallpaper) are refreshed.
    /// Native widgets ignore this – they use system NSVisualEffectView / WindowServer.
    var glassFeedSeconds: Double = 3
    /// Kept for settings compatibility. Native glass is always system-live.
    var glassLive = true
    /// Frame-rate cap for mods' requestAnimationFrame (15 / 30 / 60).
    var modFPS: Double = 30

    init() {}
    enum CodingKeys: String, CodingKey {
        case quality, codec, pauseWhenCovered, pauseOnBattery, pauseInLowPower, tintSyncSeconds, glassFeedSeconds, glassLive, modFPS
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        quality = try c.decodeIfPresent(String.self, forKey: .quality) ?? "balanced"
        codec = try c.decodeIfPresent(String.self, forKey: .codec) ?? "auto"
        pauseWhenCovered = try c.decodeIfPresent(Bool.self, forKey: .pauseWhenCovered) ?? true
        pauseOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? false
        pauseInLowPower = try c.decodeIfPresent(Bool.self, forKey: .pauseInLowPower) ?? true
        tintSyncSeconds = try c.decodeIfPresent(Double.self, forKey: .tintSyncSeconds) ?? 5
        glassFeedSeconds = try c.decodeIfPresent(Double.self, forKey: .glassFeedSeconds) ?? 3
        glassLive = try c.decodeIfPresent(Bool.self, forKey: .glassLive) ?? true
        modFPS = try c.decodeIfPresent(Double.self, forKey: .modFPS) ?? 30
    }
}

/// What the player should open for a chosen video.
struct OptimizedVideo {
    let url: URL
    /// true = black / green / blue keying was baked into the alpha channel, so play it with key "none".
    let baked: Bool
    let summary: String
}

private struct OptError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

private final class Flag {
    private let lock = NSLock()
    private var v = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return v }
    func set() { lock.lock(); v = true; lock.unlock() }
}

/// Turns whatever video the user picks into a file that plays at 60 fps with the least work for an Intel Mac:
///  - no bigger than the screen (so the GPU never scales), never upscaled
///  - H.264 8-bit 4:2:0 (decoded by Quick Sync on every Intel Mac), or HEVC when hardware HEVC exists
///  - frame rate capped at 60, bitrate chosen from resolution x fps, short GOP, BT.709, no audio
///  - black/green/blue keying (foreground) baked into HEVC-with-alpha, so no live Core Image filter at play time
/// Files that are already efficient are played as they are. Results are cached.
final class VideoOptimizer: ObservableObject {
    static let shared = VideoOptimizer()

    struct Progress: Equatable { var fraction: Double; var title: String }
    @Published private(set) var progress: [String: Progress] = [:]
    @Published private(set) var notes: [String: String] = [:]

    struct CacheEntry: Identifiable, Equatable {
        let url: URL
        let bytes: Int64
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }
    struct CacheInfo: Equatable {
        var bytes: Int64 = 0
        var entries: [CacheEntry] = []
    }
    /// What is in the optimized-video cache. Updated after every job, every clean-up and when Settings opens.
    @Published private(set) var cache = CacheInfo()

    private let queue = DispatchQueue(label: "dynawall.optimizer", qos: .utility)
    private var flags: [String: Flag] = [:]          // main thread only

    private init() {
        cleanPartials()
        refreshCache()
    }

    // MARK: public

    func resolve(url: URL, role: String, isForeground: Bool, key: String, amount: Double,
                 perf: PerfSettings, force: Bool = false, completion: @escaping (OptimizedVideo) -> Void) {
        flags[role]?.set()
        let flag = Flag()
        flags[role] = flag
        let target = Self.targetPixels()
        queue.async { [weak self] in
            guard let self = self, !flag.isSet else { return }
            let result = self.process(url: url, role: role, isForeground: isForeground, key: key,
                                      amount: amount, perf: perf, target: target, flag: flag, force: force)
            DispatchQueue.main.async {
                guard !flag.isSet else { return }
                self.progress[role] = nil
                self.notes[role] = result.summary
                completion(result)
                self.refreshCache()
            }
        }
    }

    func cancel(role: String) {
        flags[role]?.set()
        flags[role] = nil
        progress[role] = nil
        notes[role] = nil
    }

    var cacheDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Dynawall/Optimized", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Re-reads the cache folder (file sizes come from the disk, so the number is always real).
    func refreshCache() {
        let dir = cacheDir
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let keys: [URLResourceKey] = [.fileSizeKey, .totalFileAllocatedSizeKey]
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? [])
                .filter { !$0.lastPathComponent.contains(".partial") && $0.pathExtension == "mov" }
            var entries: [CacheEntry] = files.map { f in
                let v = try? f.resourceValues(forKeys: Set(keys))
                let size = Int64(v?.totalFileAllocatedSize ?? v?.fileSize ?? 0)
                return CacheEntry(url: f, bytes: size)
            }
            entries.sort { $0.bytes > $1.bytes }
            let info = CacheInfo(bytes: entries.reduce(0) { $0 + $1.bytes }, entries: entries)
            DispatchQueue.main.async { if self?.cache != info { self?.cache = info } }
        }
    }

    /// Deletes every optimized file except the ones in `keep` (the ones playing right now).
    func clearCache(keeping keep: Set<URL> = []) {
        let dir = cacheDir
        let keepPaths = Set(keep.map { $0.standardizedFileURL.path })
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for f in files where !keepPaths.contains(f.standardizedFileURL.path) && !f.lastPathComponent.contains(".partial") {
                try? FileManager.default.removeItem(at: f)
            }
            DispatchQueue.main.async { self?.refreshCache() }
        }
    }

    private func cleanPartials() {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.contains(".partial") { try? FileManager.default.removeItem(at: f) }
    }

    /// Pixels of the biggest connected screen (backing pixels, so Retina counts).
    static func targetPixels() -> CGSize {
        var w: CGFloat = 0, h: CGFloat = 0
        for s in NSScreen.screens {
            let b = s.convertRectToBacking(s.frame)
            w = max(w, b.width); h = max(h, b.height)
        }
        return (w > 0 && h > 0) ? CGSize(width: w, height: h) : CGSize(width: 1920, height: 1080)
    }

    // MARK: analysis

    private struct Info {
        var codec: FourCharCode = 0
        var size = CGSize.zero          // as displayed (rotation applied)
        var fps: Double = 0
        var bitrate: Double = 0         // bits per second, 0 = unknown
        var alpha = false
        var bits = 8
        var hdr = false
        var duration: Double = 0

        init(track: AVAssetTrack, asset: AVAsset) {
            let r = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform)
            size = CGSize(width: abs(r.width), height: abs(r.height))
            fps = Double(track.nominalFrameRate)
            bitrate = Double(track.estimatedDataRate)
            duration = asset.duration.seconds.isFinite ? asset.duration.seconds : 0
            if track.hasMediaCharacteristic(.containsAlphaChannel) { alpha = true }
            for d in track.formatDescriptions {
                let fd = d as! CMFormatDescription
                codec = CMFormatDescriptionGetMediaSubType(fd)
                if codec == kCMVideoCodecType_HEVCWithAlpha { alpha = true }
                // ProRes 4444 files usually don't set ContainsAlphaChannel; their depth is 32 when they carry alpha
                if let n = CMFormatDescriptionGetExtension(fd, extensionKey: "Depth" as CFString) as? NSNumber, n.intValue == 32 { alpha = true }
                if let n = CMFormatDescriptionGetExtension(fd, extensionKey: "ContainsAlphaChannel" as CFString) as? NSNumber, n.boolValue { alpha = true }
                if let n = CMFormatDescriptionGetExtension(fd, extensionKey: "BitsPerComponent" as CFString) as? NSNumber { bits = n.intValue }
                if let t = CMFormatDescriptionGetExtension(fd, extensionKey: "TransferFunction" as CFString) as? String,
                   t.contains("2084") || t.contains("HLG") { hdr = true }
                break
            }
        }
    }

    private struct Plan {
        var transcode = false
        var reason = ""
        var out = CGSize.zero
        var fps: Double = 30
        var codec: AVVideoCodecType = .h264
        var bitrate = 0
        var alphaOut = false
        var bake = false
    }

    private static let hevcTypes: Set<FourCharCode> = [kCMVideoCodecType_HEVC, 0x68657631 /* hev1 */]

    private static func hardwareHEVC() -> Bool { VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) }

    private func plan(info: Info, isForeground: Bool, key: String, perf: PerfSettings, target: CGSize) -> Plan {
        var p = Plan()
        let hwHEVC = Self.hardwareHEVC()

        // 1) size: cover the screen exactly, never upscale, honour the quality cap
        let cap: CGFloat = perf.quality == "efficient" ? 1920 : (perf.quality == "crisp" ? 3840 : 2560)
        var tw = target.width, th = target.height
        let long = max(tw, th)
        if long > cap { tw *= cap / long; th *= cap / long }
        let src = info.size
        let scale = min(1, max(tw / max(1, src.width), th / max(1, src.height)))
        var ow = src.width * scale, oh = src.height * scale

        // 2) codec
        p.alphaOut = isForeground && (info.alpha || key != "none")
        p.bake = isForeground && key != "none"
        if p.alphaOut {
            p.codec = .hevcWithAlpha
        } else if perf.codec == "hevc" && hwHEVC {
            p.codec = .hevc
        } else if perf.codec == "auto" && hwHEVC && max(ow, oh) > 4096 {
            p.codec = .hevc
        } else {
            p.codec = .h264
            if max(ow, oh) > 4096 { let s = 4096 / max(ow, oh); ow *= s; oh *= s }   // H.264 hardware limit
        }
        p.out = CGSize(width: CGFloat(Int(ow.rounded()) & ~1), height: CGFloat(Int(oh.rounded()) & ~1))

        // 3) frame rate: keep the source rate, never above 60
        var fps = info.fps > 1 ? info.fps : 30
        if fps > 60.5 { fps = 60 }
        p.fps = fps

        // 4) bitrate from pixels x fps (bits per pixel tuned for wallpaper-style footage)
        let bpp: Double = p.codec == .h264 ? 0.075 : (p.alphaOut ? 0.07 : 0.05)
        let q: Double = perf.quality == "efficient" ? 0.7 : (perf.quality == "crisp" ? 1.25 : 1.0)
        var br = Double(p.out.width * p.out.height) * fps * bpp * q
        br = min(50_000_000, max(2_000_000, br))
        if info.bitrate > 0 { br = min(br, max(info.bitrate * 1.3, 3_000_000)) }   // no point exceeding the source
        p.bitrate = Int(br)

        // 5) can the original be played as it is?
        let codecOK: Bool
        if p.alphaOut { codecOK = info.codec == kCMVideoCodecType_HEVCWithAlpha }
        else { codecOK = info.codec == kCMVideoCodecType_H264 || (Self.hevcTypes.contains(info.codec) && hwHEVC) }
        let tooBig = Double(src.width * src.height) > Double(p.out.width * p.out.height) * 1.1
        let tooFast = info.fps > 60.5
        let tooHeavy = info.bitrate > 0 && info.bitrate > br * 1.6
        if p.bake { p.reason = "keying is baked in so no live filter is needed" }
        else if !codecOK { p.reason = "codec isn't hardware-decoded on this Mac" }
        else if info.bits > 8 { p.reason = "10-bit video" }
        else if info.hdr { p.reason = "HDR video" }
        else if tooBig { p.reason = "larger than the screen" }
        else if tooFast { p.reason = "above 60 fps" }
        else if tooHeavy { p.reason = "bitrate is far higher than needed" }
        p.transcode = !p.reason.isEmpty
        return p
    }

    // MARK: transparency probe

    /// Looks at a few real frames and reports whether any pixel is see-through. Header flags are not reliable
    /// (ProRes 4444 often doesn't set one), and losing the alpha turns a cutout's transparent area black.
    private static func probeAlpha(_ asset: AVAsset) -> Bool {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 160, height: 160)
        gen.requestedTimeToleranceBefore = .positiveInfinity
        gen.requestedTimeToleranceAfter = .positiveInfinity
        let d = asset.duration.seconds
        let times: [Double] = (d.isFinite && d > 0) ? [0, d * 0.3, d * 0.6] : [0]
        let w = 64, h = 64
        for t in times {
            guard let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) else { continue }
            var px = [UInt8](repeating: 255, count: w * h * 4)
            let drawn: Bool = px.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { continue }
            var i = 3
            while i < px.count { if px[i] < 250 { return true }; i += 4 }
        }
        return false
    }

    // MARK: process

    private func process(url: URL, role: String, isForeground: Bool, key: String, amount: Double,
                         perf: PerfSettings, target: CGSize, flag: Flag, force: Bool) -> OptimizedVideo {
        let original = { (msg: String) in OptimizedVideo(url: url, baked: false, summary: msg) }
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return original("No video track found.") }
        var info = Info(track: track, asset: asset)
        // A foreground can be a cutout (Mask Studio): look at real pixels, not just the header
        let srcTransparent = isForeground && Self.probeAlpha(asset)
        if srcTransparent { info.alpha = true }
        let p = plan(info: info, isForeground: isForeground, key: key, perf: perf, target: target)
        let inDesc = "\(Int(info.size.width))×\(Int(info.size.height)) \(Self.codecName(info.codec))"

        if !p.transcode {
            return original("Already efficient (\(inDesc)), playing the original.")
        }

        func outDesc(_ pl: Plan) -> String {
            let rate = pl.bitrate > 0 ? " \(pl.bitrate / 1_000_000) Mbps" : ""
            return "\(Int(pl.out.width))×\(Int(pl.out.height)) \(Self.codecName(pl.codec))\(rate) \(Int(pl.fps.rounded())) fps"
        }
        let title = "Optimizing \(url.lastPathComponent) (\(p.reason))"
        let salt = force ? "r\(Int(Date().timeIntervalSince1970))" : ""

        /// Encodes (or finds in the cache) one plan. Returns the file and whether it was already cached.
        func attempt(_ pl: Plan) throws -> (URL, Bool) {
            let out = outputURL(url: url, plan: pl, key: pl.bake ? key : "none", amount: amount, role: role, salt: salt)
            if !force && FileManager.default.fileExists(atPath: out.path) { return (out, true) }
            DispatchQueue.main.async { if !flag.isSet { self.progress[role] = Progress(fraction: 0, title: title) } }
            let tmp = out.deletingPathExtension().appendingPathExtension("partial.mov")
            try? FileManager.default.removeItem(at: tmp)
            do {
                try encode(asset: asset, track: track, info: info, plan: pl, key: pl.bake ? key : "none",
                           amount: amount, to: tmp, role: role, title: title, flag: flag)
                // never keep a result that lost the transparency: that is what makes a cutout's background go black
                if srcTransparent && !Self.probeAlpha(AVURLAsset(url: tmp)) { throw OptError("the encoder dropped the transparency") }
                try? FileManager.default.removeItem(at: out)
                try FileManager.default.moveItem(at: tmp, to: out)
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                throw error
            }
            return (out, false)
        }

        let tooBig = Double(info.size.width * info.size.height) > Double(p.out.width * p.out.height) * 1.1
        do {
            let (file, cached) = try attempt(p)
            return OptimizedVideo(url: file, baked: p.bake, summary: "Optimized: \(inDesc) → \(outDesc(p))\(cached ? " (cached)" : "").")
        } catch {
            if flag.isSet { return original("Cancelled.") }
            guard p.alphaOut else {
                return original("Could not optimize (\(error.localizedDescription)). Playing the original.")
            }
            // HEVC with alpha isn't available here. Never fall back to a format without alpha: use ProRes 4444 at the
            // screen's size when that makes the file smaller, otherwise keep the original.
            if tooBig {
                var p2 = p
                p2.codec = .proRes4444
                p2.bitrate = 0
                do {
                    let (file, cached) = try attempt(p2)
                    return OptimizedVideo(url: file, baked: p2.bake,
                                          summary: "Optimized (transparency kept): \(inDesc) → \(outDesc(p2))\(cached ? " (cached)" : ""). This Mac can't encode HEVC with alpha.")
                } catch {
                    if flag.isSet { return original("Cancelled.") }
                }
            }
            return original("Transparency kept: this Mac can't encode a lighter alpha format, so the original is played (\(error.localizedDescription)).")
        }
    }

    private static func codecName(_ c: FourCharCode) -> String {
        if c == kCMVideoCodecType_H264 { return "H.264" }
        if c == kCMVideoCodecType_HEVCWithAlpha { return "HEVC+alpha" }
        if hevcTypes.contains(c) { return "HEVC" }
        if c == kCMVideoCodecType_AppleProRes4444 || c == kCMVideoCodecType_AppleProRes422 { return "ProRes" }
        return "video"
    }

    private static func codecName(_ c: AVVideoCodecType) -> String {
        c == .h264 ? "H.264" : (c == .hevcWithAlpha ? "HEVC+alpha" : (c == .proRes4444 ? "ProRes 4444" : "HEVC"))
    }

    private func outputURL(url: URL, plan p: Plan, key: String, amount: Double, role: String, salt: String) -> URL {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let sig = "v2|\(url.path)|\(mtime)|\(size)|\(Int(p.out.width))x\(Int(p.out.height))|\(p.fps)|\(p.codec.rawValue)|\(p.bitrate)|\(key)|\(key == "none" ? 0 : Int(amount * 100))|\(salt)"
        var h: UInt64 = 0xcbf29ce484222325
        for b in sig.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let stem = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "/", with: "-").prefix(40)
        return cacheDir.appendingPathComponent("\(stem)-\(String(h, radix: 16)).mov")
    }

    // MARK: encode

    private static func frameDuration(_ fps: Double) -> CMTime {
        if abs(fps - 29.97) < 0.05 { return CMTime(value: 1001, timescale: 30000) }
        if abs(fps - 59.94) < 0.1 { return CMTime(value: 1001, timescale: 60000) }
        if abs(fps - 23.976) < 0.05 { return CMTime(value: 1001, timescale: 24000) }
        return CMTime(value: 1, timescale: Int32(max(1, fps.rounded())))
    }

    private static func makeComposition(asset: AVAsset, track: AVAssetTrack, info: Info, plan p: Plan,
                                        key: String, amount: Double) -> AVVideoComposition {
        let fd = frameDuration(p.fps)
        let comp: AVMutableVideoComposition
        if key != "none" {
            // keyed: scale, then key, in one Core Image pass
            let cube = VideoKey.cube(key: key, amount: amount)
            comp = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { req in
                let ext = req.sourceImage.extent
                let s = req.renderSize.width / max(1, ext.width)
                let scaled = req.sourceImage.transformed(by: CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: -ext.minX * s, ty: -ext.minY * s))
                let keyed = VideoKey.apply(scaled, key: key, amount: amount, cube: cube)
                req.finish(with: keyed.cropped(to: CGRect(origin: .zero, size: req.renderSize)), context: nil)
            })
        } else {
            comp = AVMutableVideoComposition()
            let inst = AVMutableVideoCompositionInstruction()
            inst.timeRange = CMTimeRange(start: .zero, duration: asset.duration)
            let li = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            let sx = p.out.width / max(1, info.size.width), sy = p.out.height / max(1, info.size.height)
            li.setTransform(track.preferredTransform.concatenating(CGAffineTransform(scaleX: sx, y: sy)), at: .zero)
            inst.layerInstructions = [li]
            comp.instructions = [inst]
        }
        comp.renderSize = p.out
        comp.frameDuration = fd
        comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        comp.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return comp
    }

    private static func writerSettings(_ p: Plan, withProfile: Bool) -> [String: Any] {
        if p.codec == .proRes4444 {       // alpha fallback: big files, but it keeps the transparency and is cheap to write
            return [AVVideoCodecKey: AVVideoCodecType.proRes4444.rawValue,
                    AVVideoWidthKey: Int(p.out.width), AVVideoHeightKey: Int(p.out.height)]
        }
        var props: [String: Any] = [
            AVVideoAverageBitRateKey: p.bitrate,
            AVVideoMaxKeyFrameIntervalKey: max(1, Int(p.fps.rounded()) * 2),   // short GOP: cheap seeks and clean loops
            AVVideoExpectedSourceFrameRateKey: Int(p.fps.rounded())
        ]
        if withProfile {
            if p.codec == .h264 { props[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
            else if p.codec == .hevc { props[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main_AutoLevel as String }
        }
        return [
            AVVideoCodecKey: p.codec.rawValue,
            AVVideoWidthKey: Int(p.out.width),
            AVVideoHeightKey: Int(p.out.height),
            AVVideoCompressionPropertiesKey: props,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
    }

    private func encode(asset: AVAsset, track: AVAssetTrack, info: Info, plan p: Plan, key: String, amount: Double,
                        to url: URL, role: String, title: String, flag: Flag) throws {
        let reader = try AVAssetReader(asset: asset)
        let pixel: OSType = (p.alphaOut || key != "none") ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track],
                                                         videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixel])
        output.videoComposition = Self.makeComposition(asset: asset, track: track, info: info, plan: p, key: key, amount: amount)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw OptError("the video can't be read") }
        reader.add(output)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings = Self.writerSettings(p, withProfile: true)
        if !writer.canApply(outputSettings: settings, forMediaType: .video) {
            settings = Self.writerSettings(p, withProfile: false)
        }
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw OptError(p.alphaOut ? "HEVC with alpha can't be written on this Mac" : "this Mac can't write \(Self.codecName(p.codec))")
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw OptError("the output file can't be set up") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? OptError("writing could not start") }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else { throw reader.error ?? OptError("reading could not start") }

        let sem = DispatchSemaphore(value: 0)
        var failure: Error?
        var lastReport = Date.distantPast
        let total = max(0.1, info.duration)
        let wq = DispatchQueue(label: "dynawall.optimizer.write")

        input.requestMediaDataWhenReady(on: wq) { [weak self] in
            while input.isReadyForMoreMediaData {
                if flag.isSet {
                    failure = OptError("cancelled")
                    reader.cancelReading(); input.markAsFinished(); writer.cancelWriting(); sem.signal(); return
                }
                guard let sb = output.copyNextSampleBuffer() else {
                    input.markAsFinished()
                    if reader.status == .failed {
                        failure = reader.error ?? OptError("reading failed")
                        writer.cancelWriting(); sem.signal()
                    } else {
                        writer.finishWriting {
                            if writer.status == .failed { failure = writer.error ?? OptError("writing failed") }
                            sem.signal()
                        }
                    }
                    return
                }
                if !input.append(sb) {
                    failure = writer.error ?? OptError("writing failed")
                    reader.cancelReading(); input.markAsFinished(); writer.cancelWriting(); sem.signal(); return
                }
                let now = Date()
                if now.timeIntervalSince(lastReport) > 0.25 {
                    lastReport = now
                    let f = min(1, max(0, CMSampleBufferGetPresentationTimeStamp(sb).seconds / total))
                    DispatchQueue.main.async {
                        if !flag.isSet { self?.progress[role] = Progress(fraction: f, title: title) }
                    }
                }
            }
        }
        sem.wait()
        if let f = failure { throw f }
    }
}
