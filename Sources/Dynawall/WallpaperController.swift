// Dynawall · by Neoblizz7x
import AppKit
import AVFoundation
import SwiftUI
import Combine

final class LoopingVideoView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private(set) var currentURL: URL?
    private var wantsPause = false

    /// Playback position inside the current loop, used to grab the frame that is on screen right now.
    var currentSeconds: Double {
        let t = player?.currentTime().seconds ?? 0
        return t.isFinite ? max(0, t) : 0
    }

    /// `opaque: true` for the bottom video: nothing is behind it, so the compositor can skip blending.
    convenience init(opaque: Bool) {
        self.init(frame: .zero)
        layer?.isOpaque = opaque
        playerLayer.isOpaque = opaque
        if opaque {
            layer?.backgroundColor = NSColor.black.cgColor
            playerLayer.backgroundColor = NSColor.black.cgColor
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.isOpaque = false
        playerLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(playerLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { layer?.isOpaque ?? false }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }

    /// Plays the file as it is. For a foreground cutout the file's own alpha matte is what makes the see-through
    /// parts: there is no video composition and no Core Image filter, so the decoder feeds the layer directly and the
    /// window server blends it (premultiplied alpha) with the layers below.
    func load(_ url: URL?) {
        if url == currentURL, url != nil { return }
        player?.pause()
        looper = nil
        player = nil
        playerLayer.player = nil
        currentURL = url
        guard let url = url else { return }
        let p = AVQueuePlayer()
        p.isMuted = true
        p.volume = 0
        p.automaticallyWaitsToMinimizeStalling = false
        if #available(macOS 12.0, *) { p.preventsDisplaySleepDuringVideoPlayback = false }
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        looper = AVPlayerLooper(player: p, templateItem: item)
        player = p
        playerLayer.player = p
        if !wantsPause { p.play() }
    }

    /// Opacity of the whole layer (done by the compositor) and how the picture is fitted.
    func setStyle(opacity: Double, fit: Bool) {
        let o = Float(min(1, max(0, opacity)))
        if layer?.opacity != o { layer?.opacity = o }
        let g: AVLayerVideoGravity = fit ? .resizeAspect : .resizeAspectFill
        if playerLayer.videoGravity != g { playerLayer.videoGravity = g }
    }

    func setPaused(_ paused: Bool) {
        guard paused != wantsPause else { return }
        wantsPause = paused
        if paused { player?.pause() } else { player?.play() }
    }
}

/// One borderless window per screen, pinned at desktop level
/// (above the system wallpaper, below desktop icons).
final class WallpaperWindow: NSWindow {
    let back = LoopingVideoView(opaque: true)
    /// Up to SettingsStore.maxFronts cutout layers, lowest first. Empty ones are hidden (the compositor skips them).
    let fronts: [LoopingVideoView] = (0..<SettingsStore.maxFronts).map { _ in LoopingVideoView() }
    let screenRef: NSScreen
    let widgets: NSHostingView<WidgetLayerView>
    let modsBG: NSHostingView<ModLayerView>
    let modsMid: NSHostingView<ModLayerView>
    let modsTop: NSHostingView<ModLayerView>

    var onOcclusion: (() -> Void)?
    private var occlusionKnown = false
    private var occlusionObserver: NSObjectProtocol?

    /// true once macOS has told us the window is fully hidden behind other windows / a full-screen app.
    var covered: Bool { occlusionKnown && !occlusionState.contains(.visible) }

    init(screen: NSScreen, store: SettingsStore) {
        widgets = NSHostingView(rootView: WidgetLayerView(store: store))
        modsBG = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .background))
        modsMid = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .middle))
        modsTop = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .top))
        screenRef = screen
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false

        let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        // Order matters: back -> background mods -> widgets -> mods (behind subject) -> foregrounds -> mods (in front)
        let order: [NSView] = [back, modsBG, widgets, modsMid] + fronts + [modsTop]
        for v in order {
            v.frame = container.bounds
            v.autoresizingMask = [.width, .height]
            container.addSubview(v)
        }
        contentView = container
        setFrame(screen.frame, display: true)
        applyVisibility(store)

        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main) { [weak self] _ in
            self?.occlusionKnown = true
            self?.onOcclusion?()
        }
    }

    deinit {
        if let o = occlusionObserver { NotificationCenter.default.removeObserver(o) }
    }

    /// Layers with nothing on them are hidden, so the compositor doesn't blend empty transparent surfaces
    /// over the video 60 times a second.
    func applyVisibility(_ store: SettingsStore) {
        for (i, v) in fronts.enumerated() {
            let l = i < store.fronts.count ? store.fronts[i] : nil
            v.isHidden = !(l?.enabled == true && l?.url != nil)
            v.setStyle(opacity: l?.opacity ?? 1, fit: l?.fit ?? false)
        }
        widgets.isHidden = store.widgets.isEmpty
        func has(_ l: ModLayer) -> Bool { store.mods.contains { $0.enabled && $0.layer == l } }
        modsBG.isHidden = !has(.background)
        modsMid.isHidden = !has(.middle)
        modsTop.isHidden = !has(.top)
    }

    /// Borderless windows are normally pushed below the menu bar; keep the full screen frame instead.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class WallpaperController {
    /// Files being played right now (the optimized-cache cleaner must not delete these).
    static var activeFiles: [URL] = []
    static weak var shared: WallpaperController?

    private let store: SettingsStore
    private var windows: [WallpaperWindow] = []
    private var bag = Set<AnyCancellable>()
    private(set) var paused = false
    private var governor: PlaybackGovernor!
    private struct Slot { var key: String; var role: String; var video: OptimizedVideo? }
    private var back: OptimizedVideo?
    private var slots: [Slot?] = Array(repeating: nil, count: SettingsStore.maxFronts)
    private var lastPerf: PerfSettings
    private var refreshWork: DispatchWorkItem?
    private var reencodeWork: DispatchWorkItem?

    init(store: SettingsStore) {
        self.store = store
        self.lastPerf = store.perf
        governor = PlaybackGovernor { [weak self] in self?.scheduleRefresh() }
        Self.shared = self
        rebuild()
        resolveAll()

        store.$backVideoURL.dropFirst().sink { [weak self] u in
            self?.resolveBack(u, perf: store.perf)
        }.store(in: &bag)
        store.$fronts
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncFronts() }
            .store(in: &bag)

        // Any settings change: refresh which layers are visible (after the change has landed).
        store.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self = self else { return }
            self.windows.forEach { $0.applyVisibility(self.store) }
            let perf = self.store.perf
            if perf != self.lastPerf {
                let reencode = perf.quality != self.lastPerf.quality || perf.codec != self.lastPerf.codec
                let tint = perf.tintSyncSeconds != self.lastPerf.tintSyncSeconds
                self.lastPerf = perf
                self.refreshPlayback()
                if tint { DesktopSync.shared.reschedule() }
                if reencode {
                    self.reencodeWork?.cancel()
                    let w = DispatchWorkItem { [weak self] in self?.resolveAll() }
                    self.reencodeWork = w
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
                }
            }
        }.store(in: &bag)

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
            self?.rebuild()
            self?.resolveAll()        // instant when the screen size didn't change (cache hit)
        }
    }

    // MARK: videos

    private func resolveAll() {
        resolveBack(store.backVideoURL, perf: store.perf)
        syncFronts(reload: true)
    }

    static func role(for id: UUID) -> String { "front-" + id.uuidString }

    private func updateActive() {
        Self.activeFiles = ([back?.url] + slots.map { $0?.video?.url }).compactMap { $0 }
    }

    private func resolveBack(_ u: URL?, perf: PerfSettings, force: Bool = false) {
        guard let u = u else {
            VideoOptimizer.shared.cancel(role: "back")
            back = nil
            windows.forEach { $0.back.load(nil) }
            DesktopSync.shared.apply(video: nil)
            updateActive()
            return
        }
        DesktopSync.shared.apply(video: u)
        // The previous video keeps playing while a new one is being optimized.
        VideoOptimizer.shared.resolve(url: u, role: "back", isForeground: false, perf: perf, force: force) { [weak self] r in
            guard let self = self else { return }
            self.back = r
            self.windows.forEach { $0.back.load(r.url) }
            self.updateActive()
            if force { VideoOptimizer.shared.clearCache(keeping: Set(Self.activeFiles)) }
        }
    }

    /// Makes the playing foregrounds match Settings: slot i shows layer i of the list. A slot is only touched when
    /// its layer or file changed (or `reload` / `force`), so editing opacity never restarts a video.
    private func syncFronts(reload: Bool = false, force: Bool = false) {
        let perf = store.perf
        let layers = Array(store.fronts.prefix(SettingsStore.maxFronts))
        for i in 0..<SettingsStore.maxFronts {
            guard i < layers.count, layers[i].enabled, let url = layers[i].url else { clearSlot(i); continue }
            let key = "\(layers[i].id.uuidString)|\(url.path)"
            if !reload && !force && slots[i]?.key == key { continue }
            resolveFront(slot: i, key: key, url: url, role: Self.role(for: layers[i].id), perf: perf, force: force)
        }
        windows.forEach { $0.applyVisibility(store) }
    }

    private func clearSlot(_ i: Int) {
        guard let s = slots[i] else { return }
        VideoOptimizer.shared.cancel(role: s.role)
        slots[i] = nil
        windows.forEach { $0.fronts[i].load(nil) }
        updateActive()
    }

    private func resolveFront(slot i: Int, key: String, url: URL, role: String, perf: PerfSettings, force: Bool) {
        if let old = slots[i], old.role != role { clearSlot(i) }   // another layer moved into this slot
        // the previous file of the same layer keeps playing while the new one is being optimized
        slots[i] = Slot(key: key, role: role, video: slots[i]?.video)
        VideoOptimizer.shared.resolve(url: url, role: role, isForeground: true, perf: perf, force: force) { [weak self] r in
            guard let self = self, self.slots[i]?.key == key else { return }
            self.slots[i]?.video = r
            self.windows.forEach { $0.fronts[i].load(r.url) }
            self.updateActive()
            if force { VideoOptimizer.shared.clearCache(keeping: Set(Self.activeFiles)) }
        }
    }

    /// Settings > Performance > "Re-optimize": encodes the current videos again; the old files are removed afterwards.
    func reoptimizeAll() {
        resolveBack(store.backVideoURL, perf: store.perf, force: true)
        syncFronts(force: true)
    }

    // MARK: windows

    func rebuild() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { WallpaperWindow(screen: $0, store: store) }
        for w in windows {
            w.onOcclusion = { [weak self] in self?.scheduleRefresh() }
            if let b = back { w.back.load(b.url) }
            for (i, s) in slots.enumerated() { if let v = s?.video { w.fronts[i].load(v.url) } }
            w.orderBack(nil)
        }
        refreshPlayback()
        // keep the menu bar tint in step with the wallpaper (also covers screens being plugged in)
        DesktopSync.shared.apply(video: store.backVideoURL, force: true)
        DesktopSync.shared.startLive { [weak self] in self?.windows ?? [] }
    }

    // MARK: pausing

    func setPaused(_ p: Bool) {
        paused = p
        refreshPlayback()
    }

    /// Window drags and Mission Control make occlusion flap; settle for a moment before acting.
    private func scheduleRefresh() {
        refreshWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refreshPlayback() }
        refreshWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: w)
    }

    /// Each screen plays only while it is on show, nobody is asleep / locked, and the power rules allow it.
    func refreshPlayback() {
        let perf = store.perf
        let all = paused || governor.shouldPauseAll(perf)
        var anyPlaying = false
        for w in windows {
            let p = all || (perf.pauseWhenCovered && w.covered)
            w.back.setPaused(p)
            w.fronts.forEach { $0.setPaused(p) }
            if !p { anyPlaying = true }
        }
        // mods see `vw.paused`, and the background timers stand down too
        SystemMonitor.shared.paused = !anyPlaying
        DesktopSync.shared.paused = !anyPlaying
    }
}
