// Dynawall · by Neoblizz7x
import Foundation
import AVFoundation
import AppKit
import Combine

struct StudioError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct MaskProject: Codable {
    var video: String
    var shapes: [MaskShape]
    var auto: String
    var feather: Double
    var expand: Double
    var invert: Bool
    var trimIn: Double
    var trimOut: Double
}

final class MaskModel: ObservableObject {
    enum Tool: String { case draw, edit, hand }

    let player = AVPlayer()
    let box = SnapshotBox()
    private(set) var asset: AVURLAsset?

    @Published var url: URL?
    @Published var duration: Double = 0
    @Published var videoSize = CGSize(width: 16, height: 9)
    @Published var fps: Double = 30
    @Published var currentTime: Double = 0
    @Published var isPlaying = false

    @Published var shapes: [MaskShape] = [] { didSet { commit() } }
    @Published var selectedID: UUID?
    @Published var drawingID: UUID? { didSet { commit() } }
    @Published var tool: Tool = .draw {
        didSet { if tool == .edit && drawingID != nil { cancelDrawing() } }
    }
    @Published var drawSubtract = false

    @Published var auto = "off" { didSet { commit() } }
    @Published var feather = 1.5 { didSet { commit() } }
    @Published var expand = 0.0 { didSet { commit() } }
    @Published var invert = false { didSet { commit() } }
    @Published var matte = false { didSet { commit() } }

    @Published var viewZoom: CGFloat = 1
    @Published var viewPan = CGPoint.zero
    @Published var previewBG = "checker"

    @Published var trimIn = 0.0
    @Published var trimOut = 0.0

    @Published var exporting = false
    @Published var progress = 0.0
    @Published var status = ""
    @Published var lastExport: URL?
    var onFinished: ((URL) -> Void)?

    private var timeObserver: Any?
    private var refreshWork: DispatchWorkItem?
    private var cancelFlag = false
    private let keyEps = 0.02
    private var undoStack: [[MaskShape]] = []
    private var redoStack: [[MaskShape]] = []
    private static var clipboard: [MaskShape] = []

    init() {
        player.isMuted = true
        player.actionAtItemEnd = .pause
    }

    // MARK: - Loading & playback

    func load(_ url: URL) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            status = "That file has no video track."
            return
        }
        self.asset = asset
        self.url = url
        let size = track.naturalSize.applying(track.preferredTransform)
        videoSize = CGSize(width: abs(size.width), height: abs(size.height))
        fps = track.nominalFrameRate > 0 ? Double(track.nominalFrameRate) : 30
        duration = asset.duration.seconds
        trimIn = 0
        trimOut = duration
        shapes = []
        undoStack = []
        redoStack = []
        selectedID = nil
        drawingID = nil
        viewZoom = 1
        viewPan = .zero
        status = ""
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = makeComposition(asset: asset, accurate: false)
        player.replaceCurrentItem(with: item)
        installObserver()
        isPlaying = false
        currentTime = 0
        commit()
    }

    private func installObserver() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            guard let self = self else { return }
            self.currentTime = t.seconds
            if self.isPlaying && self.trimOut > self.trimIn && t.seconds >= self.trimOut { self.seek(self.trimIn) }
        }
    }

    func togglePlay() {
        guard player.currentItem != nil else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if currentTime >= trimOut - 0.05 { seek(trimIn) }
            player.play()
            isPlaying = true
        }
    }

    func seek(_ t: Double) {
        let c = max(0, min(duration, t))
        player.seek(to: CMTime(seconds: c, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = c
    }

    func step(_ frames: Int) {
        player.pause()
        isPlaying = false
        seek(currentTime + Double(frames) / fps)
    }

    private func makeComposition(asset: AVURLAsset, accurate: Bool) -> AVVideoComposition {
        let box = self.box
        return AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let out = MaskProcessor.process(request.sourceImage,
                                            time: request.compositionTime.seconds,
                                            snap: box.get(), accurate: accurate)
            request.finish(with: out, context: nil)
        })
    }

    private func commit() {
        let drawn = drawingID
        box.set(MaskSnapshot(shapes: shapes.filter { $0.id != drawn }, auto: auto, feather: feather, expand: expand, invert: invert, matte: matte))
        refreshWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refreshFrame() }
        refreshWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: w)
    }

    /// Re-renders the current frame after a settings change while paused.
    func refreshFrame() {
        guard !isPlaying, player.currentItem != nil else { return }
        player.seek(to: player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - Shape editing

    func indexOf(_ id: UUID) -> Int? { shapes.firstIndex { $0.id == id } }

    @discardableResult
    func newShape(first: Pt) -> UUID {
        pushUndo()
        let s = MaskShape(name: "\(drawSubtract ? "Cut" : "Shape") \(shapes.count + 1)",
                          subtract: drawSubtract,
                          keys: [MaskKey(t: currentTime, pts: [first])])
        shapes.append(s)
        selectedID = s.id
        drawingID = s.id
        return s.id
    }

    func addPoint(_ p: Pt) {
        guard let id = drawingID, let i = indexOf(id) else { return }
        for k in shapes[i].keys.indices { shapes[i].keys[k].pts.append(p) }
    }

    /// Number of points placed so far in the shape being drawn.
    var drawingPointCount: Int {
        guard let id = drawingID, let i = indexOf(id) else { return 0 }
        return shapes[i].keys.first?.pts.count ?? 0
    }

    /// The shape only joins up into a polygon when the user clicks its first point again (needs 3+ points).
    func closeDrawing() {
        guard drawingID != nil, drawingPointCount >= 3 else { return }
        drawingID = nil
        if tool == .draw { tool = .edit }
    }

    /// Takes back the last point while drawing (Delete / Cmd-Z). Removing the only point cancels the shape.
    func removeLastPoint() {
        guard let id = drawingID, let i = indexOf(id) else { return }
        if drawingPointCount <= 1 { cancelDrawing(); return }
        for k in shapes[i].keys.indices { shapes[i].keys[k].pts.removeLast() }
    }

    func cancelDrawing() {
        guard let id = drawingID else { return }
        drawingID = nil
        if let i = indexOf(id) {
            shapes.remove(at: i)
            // the shape never existed as far as undo is concerned
            if !undoStack.isEmpty { undoStack.removeLast() }
        }
        selectedID = nil
    }

    // MARK: - Undo / redo

    func pushUndo() {
        undoStack.append(shapes)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func undo() {
        if drawingID != nil { removeLastPoint(); return }
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(shapes)
        shapes = prev
        if let id = selectedID, indexOf(id) == nil { selectedID = nil }
    }

    func redo() {
        guard drawingID == nil, let next = redoStack.popLast() else { return }
        undoStack.append(shapes)
        shapes = next
        if let id = selectedID, indexOf(id) == nil { selectedID = nil }
    }

    // MARK: - Clipboard

    func copySelected() {
        guard let id = selectedID, let i = indexOf(id), drawingID == nil else { return }
        MaskModel.clipboard = [shapes[i]]
    }

    func cutSelected() {
        guard drawingID == nil, selectedID != nil else { return }
        copySelected()
        deleteSelected()
    }

    func paste() {
        guard drawingID == nil, let src = MaskModel.clipboard.first else { return }
        pushUndo()
        var s = src
        s.id = UUID()
        s.name = src.name.hasSuffix(" copy") ? src.name : src.name + " copy"
        for k in s.keys.indices {
            s.keys[k].pts = s.keys[k].pts.map { Pt(x: $0.x + 0.02, y: $0.y + 0.02) }
        }
        shapes.append(s)
        selectedID = s.id
        MaskModel.clipboard = [s]          // pasting again keeps stepping the offset
    }

    func duplicateSelected() {
        guard drawingID == nil, selectedID != nil else { return }
        copySelected()
        paste()
    }

    /// Tab / Shift-Tab: select the next / previous shape.
    func selectNext(_ dir: Int) {
        guard !shapes.isEmpty, drawingID == nil else { return }
        let cur = selectedID.flatMap { indexOf($0) } ?? (dir > 0 ? -1 : 0)
        let n = shapes.count
        selectedID = shapes[((cur + dir) % n + n) % n].id
    }

    /// Nudges the selected shape (in video space) at the current time, making a keyframe if needed.
    func nudgeSelected(dx: Double, dy: Double) {
        guard drawingID == nil, let id = selectedID, let si = indexOf(id) else { return }
        pushUndo()
        let ki = ensureKey(si)
        shapes[si].keys[ki].pts = shapes[si].keys[ki].pts.map { Pt(x: $0.x + dx, y: $0.y + dy) }
    }

    // MARK: - View helpers

    func zoomBy(_ f: CGFloat) { viewZoom = min(40, max(0.2, viewZoom * f)) }
    func fitView() { viewZoom = 1; viewPan = .zero }

    /// Makes sure the shape has a keyframe at the current time and returns its index.
    @discardableResult
    func ensureKey(_ si: Int) -> Int {
        let t = currentTime
        if let ki = shapes[si].keys.firstIndex(where: { abs($0.t - t) < keyEps }) { return ki }
        let pts = shapes[si].points(at: t)
        shapes[si].keys.append(MaskKey(t: t, pts: pts))
        shapes[si].keys.sort { $0.t < $1.t }
        return shapes[si].keys.firstIndex(where: { abs($0.t - t) < keyEps }) ?? 0
    }

    func moveVertex(shape id: UUID, index vi: Int, to p: Pt, keyIndex ki: Int) {
        guard let si = indexOf(id), ki < shapes[si].keys.count, vi < shapes[si].keys[ki].pts.count else { return }
        shapes[si].keys[ki].pts[vi] = p
    }

    func setPoints(shape id: UUID, keyIndex ki: Int, pts: [Pt]) {
        guard let si = indexOf(id), ki < shapes[si].keys.count else { return }
        shapes[si].keys[ki].pts = pts
    }

    func insertVertex(shape id: UUID, after vi: Int) {
        guard let si = indexOf(id) else { return }
        pushUndo()
        for k in shapes[si].keys.indices {
            var pts = shapes[si].keys[k].pts
            guard vi < pts.count else { continue }
            let a = pts[vi], b = pts[(vi + 1) % pts.count]
            pts.insert(Pt(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), at: vi + 1)
            shapes[si].keys[k].pts = pts
        }
    }

    func deleteVertex(shape id: UUID, index vi: Int) {
        guard let si = indexOf(id), (shapes[si].keys.first?.pts.count ?? 0) > 3 else { return }
        pushUndo()
        for k in shapes[si].keys.indices where vi < shapes[si].keys[k].pts.count {
            shapes[si].keys[k].pts.remove(at: vi)
        }
    }

    func addKeyHere() {
        guard let id = selectedID, let si = indexOf(id) else { return }
        pushUndo()
        ensureKey(si)
    }

    func deleteKeyHere() {
        guard let id = selectedID, let si = indexOf(id), shapes[si].keys.count > 1 else { return }
        pushUndo()
        shapes[si].keys.removeAll { abs($0.t - currentTime) < keyEps }
        if shapes[si].keys.isEmpty { shapes.remove(at: si); selectedID = nil }
    }

    func deleteSelected() {
        guard let id = selectedID, let i = indexOf(id) else { return }
        if drawingID == id { cancelDrawing(); return }
        pushUndo()
        shapes.remove(at: i)
        selectedID = nil
    }

    func clearAll() {
        if drawingID != nil { cancelDrawing() }
        guard !shapes.isEmpty else { return }
        pushUndo()
        shapes = []
        selectedID = nil
        drawingID = nil
    }

    // MARK: - File panels (also used by Cmd-O / Cmd-S)

    func openVideoPanel() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ["mp4", "mov", "m4v"]
        p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url { load(u) }
    }

    func openProjectPanel() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ["dymask", "vwmask"]          // .vwmask = old projects
        p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url { openProject(from: u) }
    }

    func saveProjectPanel() {
        guard url != nil else { return }
        let p = NSSavePanel()
        p.allowedFileTypes = ["dymask"]
        p.nameFieldStringValue = (url?.deletingPathExtension().lastPathComponent ?? "mask") + ".dymask"
        if p.runModal() == .OK, let u = p.url { saveProject(to: u) }
    }

    /// Handles a file dropped on the studio: a video loads, a .dymask (or old .vwmask) project opens.
    @discardableResult
    func handleDrop(_ u: URL) -> Bool {
        switch u.pathExtension.lowercased() {
        case "mp4", "mov", "m4v": load(u); return true
        case "dymask", "vwmask": openProject(from: u); return true
        default:
            status = "Drop a video (.mp4, .mov, .m4v) or a .dymask project (old .vwmask works too)."
            return false
        }
    }

    // MARK: - Projects

    func saveProject(to url: URL) {
        guard let v = self.url else { return }
        let p = MaskProject(video: v.path, shapes: shapes, auto: auto, feather: feather, expand: expand,
                            invert: invert, trimIn: trimIn, trimOut: trimOut)
        do {
            let data = try JSONEncoder().encode(p)
            try data.write(to: url)
            status = "Project saved."
        } catch { status = "Could not save project: \(error.localizedDescription)" }
    }

    func openProject(from url: URL) {
        do {
            let p = try JSONDecoder().decode(MaskProject.self, from: Data(contentsOf: url))
            load(URL(fileURLWithPath: p.video))
            guard self.url != nil else { return }
            shapes = p.shapes
            auto = p.auto
            feather = p.feather
            expand = p.expand
            invert = p.invert
            trimIn = p.trimIn
            trimOut = p.trimOut
            status = "Project opened."
        } catch { status = "Could not open project: \(error.localizedDescription)" }
    }

    // MARK: - Export (HEVC with alpha or ProRes 4444)

    func cancelExport() { cancelFlag = true }

    func export(name: String, prores: Bool) {
        guard let asset = asset, !exporting, let track = asset.tracks(withMediaType: .video).first else { return }

        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Dynawall/Cutouts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        let stem = safe.isEmpty ? "Cutout" : safe
        var outURL = dir.appendingPathComponent(stem + ".mov")
        var n = 2
        while FileManager.default.fileExists(atPath: outURL.path) {
            outURL = dir.appendingPathComponent("\(stem) \(n).mov")
            n += 1
        }

        exporting = true
        cancelFlag = false
        progress = 0
        status = "Exporting… (auto cut-out is slower in export, it uses the high-quality model)"
        let comp = makeComposition(asset: asset, accurate: true)
        let size = comp.renderSize
        let tin = trimIn, tout = max(trimIn + 0.1, trimOut)
        let url = outURL

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var note = ""
            do {
                let reader = try AVAssetReader(asset: asset)
                reader.timeRange = CMTimeRange(start: CMTime(seconds: tin, preferredTimescale: 600),
                                               end: CMTime(seconds: tout, preferredTimescale: 600))
                let out = AVAssetReaderVideoCompositionOutput(
                    videoTracks: [track],
                    videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                out.videoComposition = comp
                guard reader.canAdd(out) else { throw StudioError(message: "Could not read the video.") }
                reader.add(out)

                let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
                var settings: [String: Any] = [AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)]
                settings[AVVideoCodecKey] = prores ? AVVideoCodecType.proRes4444.rawValue : AVVideoCodecType.hevcWithAlpha.rawValue
                if !prores {
                    settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: Int(size.width * size.height * 3)]
                }
                if !writer.canApply(outputSettings: settings, forMediaType: .video) {
                    guard !prores else { throw StudioError(message: "ProRes 4444 is not available on this Mac.") }
                    settings = [AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
                                AVVideoCodecKey: AVVideoCodecType.proRes4444.rawValue]
                    guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
                        throw StudioError(message: "Neither HEVC with alpha nor ProRes 4444 can be written on this Mac.")
                    }
                    note = " (HEVC with alpha isn't available on this Mac, so ProRes 4444 was used. The file is larger.)"
                }
                let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
                input.expectsMediaDataInRealTime = false
                guard writer.canAdd(input) else { throw StudioError(message: "Could not set up the output file.") }
                writer.add(input)
                guard writer.startWriting() else { throw writer.error ?? StudioError(message: "Could not start writing.") }
                writer.startSession(atSourceTime: reader.timeRange.start)
                guard reader.startReading() else { throw reader.error ?? StudioError(message: "Could not start reading.") }

                let total = tout - tin
                while let sb = out.copyNextSampleBuffer() {
                    if self?.cancelFlag == true {
                        reader.cancelReading(); writer.cancelWriting()
                        throw StudioError(message: "Cancelled.")
                    }
                    while !input.isReadyForMoreMediaData && writer.status != .failed { Thread.sleep(forTimeInterval: 0.005) }
                    if writer.status == .failed { break }
                    input.append(sb)
                    let pts = CMSampleBufferGetPresentationTimeStamp(sb).seconds
                    DispatchQueue.main.async { self?.progress = min(1, max(0, (pts - tin) / total)) }
                }
                input.markAsFinished()
                let sem = DispatchSemaphore(value: 0)
                writer.finishWriting { sem.signal() }
                sem.wait()
                if writer.status == .failed { throw writer.error ?? StudioError(message: "Writing failed.") }

                let finalNote = note
                DispatchQueue.main.async {
                    self?.exporting = false
                    self?.progress = 1
                    self?.lastExport = url
                    self?.status = "Saved \(url.lastPathComponent) and added it as a foreground layer." + finalNote
                    self?.onFinished?(url)
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
                let msg = error.localizedDescription
                DispatchQueue.main.async {
                    self?.exporting = false
                    self?.status = "Export failed: \(msg)"
                }
            }
        }
    }
}
