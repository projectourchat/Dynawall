// Dynawall · by Neoblizz7x
import AppKit
import AVFoundation

/// The menu bar is tinted by macOS from the *real* desktop picture, which our wallpaper window can't change
/// (the window only sits on top of it). So we also set a still frame of the background video as the
/// system wallpaper, and put the user's original wallpaper back when the video is removed or the app quits.
final class DesktopSync {
    static let shared = DesktopSync()

    private let defaultsKey = "desktop.originals.v1"
    private var lastVideo: URL?
    private var token = 0

    private var framesDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Dynawall/Frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private func screenID(_ s: NSScreen) -> String {
        let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return n.map { "\($0)" } ?? s.localizedName
    }

    private func isOurs(_ u: URL) -> Bool { u.path.contains("/Dynawall/Frames/") || u.path.contains("/VideoWallpaper/Frames/") }

    // MARK: originals

    private func rememberOriginals() {
        var saved = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        for s in NSScreen.screens {
            let id = screenID(s)
            guard saved[id] == nil, let u = NSWorkspace.shared.desktopImageURL(for: s), !isOurs(u) else { continue }
            saved[id] = u.path
        }
        UserDefaults.standard.set(saved, forKey: defaultsKey)
    }

    func restore() {
        token += 1
        lastVideo = nil
        guard let saved = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] else { return }
        for s in NSScreen.screens {
            guard let p = saved[screenID(s)], FileManager.default.fileExists(atPath: p) else { continue }
            try? NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: p), for: s, options: [:])
        }
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    // MARK: live sync (menu bar follows the moving wallpaper)

    var paused = false
    private var timer: Timer?
    private var provider: (() -> [WallpaperWindow])?
    private var busy = false
    private var flip = false
    private var lastColor: [String: [CGFloat]] = [:]
    private var generators: [URL: AVAssetImageGenerator] = [:]
    private let queue = DispatchQueue(label: "desktopsync", qos: .utility)

    /// Every second, grabs the frame the wallpaper is showing right now and, when the top of the picture
    /// (the part the menu bar is tinted from) has changed colour, sets it as the system wallpaper.
    func startLive(_ windows: @escaping () -> [WallpaperWindow]) {
        provider = windows
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        guard !paused, !busy, let wins = provider?() else { return }
        let jobs = wins.compactMap { w -> (NSScreen, String, URL, Double)? in
            guard let u = w.back.currentURL else { return nil }
            return (w.screenRef, screenID(w.screenRef), u, w.back.currentSeconds)
        }
        guard !jobs.isEmpty else { return }
        rememberOriginals()
        busy = true
        flip.toggle()
        let suffix = flip ? "a" : "b"
        let dir = framesDir
        queue.async { [weak self] in
            guard let self = self else { return }
            var out: [(NSScreen, URL)] = []
            for (screen, id, url, secs) in jobs {
                guard let cg = self.grab(url, at: secs), let c = self.topColor(cg) else { continue }
                if let last = self.lastColor[id], abs(last[0] - c[0]) + abs(last[1] - c[1]) + abs(last[2] - c[2]) < 0.03 { continue }
                let file = dir.appendingPathComponent("live-\(id)-\(suffix).jpg")
                let rep = NSBitmapImageRep(cgImage: cg)
                guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]),
                      (try? data.write(to: file)) != nil else { continue }
                self.lastColor[id] = c
                out.append((screen, file))
            }
            DispatchQueue.main.async {
                self.busy = false
                let opts: [NSWorkspace.DesktopImageOptionKey: Any] = [
                    .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
                    .allowClipping: NSNumber(value: true)
                ]
                for (s, f) in out { try? NSWorkspace.shared.setDesktopImageURL(f, for: s, options: opts) }
            }
        }
    }

    private func grab(_ url: URL, at secs: Double) -> CGImage? {
        let gen: AVAssetImageGenerator
        if let g = generators[url] { gen = g } else {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 1280, height: 720)
            g.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            g.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            generators = [url: g]          // only the current video is kept
            gen = g
        }
        let dur = gen.asset.duration.seconds
        let t = dur.isFinite && dur > 0 ? min(secs, max(0, dur - 0.05)) : secs
        return try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil)
    }

    /// Average colour of the top strip of the picture (what the menu bar sits over).
    private func topColor(_ cg: CGImage) -> [CGFloat]? {
        let h = max(1, Int(Double(cg.height) * 0.06))
        guard let strip = cg.cropping(to: CGRect(x: 0, y: 0, width: cg.width, height: h)),
              let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let p = data.assumingMemoryBound(to: UInt8.self)
        return [CGFloat(p[0]) / 255, CGFloat(p[1]) / 255, CGFloat(p[2]) / 255]
    }

    // MARK: apply

    /// Call whenever the background video changes, or the screens change. `nil` puts the original wallpaper back.
    func apply(video: URL?, force: Bool = false) {
        guard let video = video else { restore(); return }
        if !force && video == lastVideo { return }
        lastVideo = video
        token += 1
        let my = token
        queue.async { [weak self] in self?.lastColor = [:] }   // new video: re-sync right away
        rememberOriginals()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self, let frame = self.makeFrame(from: video) else { return }
            DispatchQueue.main.async {
                guard my == self.token else { return }   // a newer video replaced this one
                let opts: [NSWorkspace.DesktopImageOptionKey: Any] = [
                    .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
                    .allowClipping: NSNumber(value: true)
                ]
                for s in NSScreen.screens {
                    try? NSWorkspace.shared.setDesktopImageURL(frame, for: s, options: opts)
                }
            }
        }
    }

    private func makeFrame(from video: URL) -> URL? {
        // stable name (hashValue changes every launch); the modification date makes a replaced file get a fresh image
        var h: UInt64 = 5381
        for b in video.path.utf8 { h = (h &* 33) &+ UInt64(b) }
        let out = framesDir.appendingPathComponent("frame-\(h).jpg")
        let asset = AVURLAsset(url: video)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .positiveInfinity
        gen.requestedTimeToleranceAfter = .positiveInfinity
        let d = asset.duration.seconds
        let t = CMTime(seconds: d.isFinite && d > 0 ? d * 0.25 : 0, preferredTimescale: 600)
        guard let cg = try? gen.copyCGImage(at: t, actualTime: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) else { return nil }
        do { try data.write(to: out); return out } catch { return nil }
    }
}
