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
    private var currentKey = "none"
    private var currentAmount = 0.5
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

    /// key: "none" uses the file's own alpha; "black" / "green" / "blue" key that colour out (live filter, only
    /// used when the keying could not be baked into the file).
    func load(_ url: URL?, key: String = "none", amount: Double = 0.5) {
        if url == currentURL, url != nil, key == currentKey, amount == currentAmount { return }
        player?.pause()
        looper = nil
        player = nil
        playerLayer.player = nil
        currentURL = url
        currentKey = key
        currentAmount = amount
        guard let url = url else { return }
        let p = AVQueuePlayer()
        p.isMuted = true
        p.volume = 0
        p.automaticallyWaitsToMinimizeStalling = false
        if #available(macOS 12.0, *) { p.preventsDisplaySleepDuringVideoPlayback = false }
        let item = VideoKey.makeItem(url: url, key: key, amount: amount)
        item.preferredForwardBufferDuration = 2
        looper = AVPlayerLooper(player: p, templateItem: item)
        player = p
        playerLayer.player = p
        if !wantsPause { p.play() }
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
    let front = LoopingVideoView()
    let screenRef: NSScreen
    let widgets: NSHostingView<WidgetLayerView>
    let modsBG: NSHostingView<ModLayerView>
    let modsMid: NSHostingView<ModLayerView>
    let modsTop: NSHostingView<ModLayerView>
    let backdrop: BackdropModel

    var onOcclusion: (() -> Void)?
    private var occlusionKnown = false
    private var occlusionObserver: NSObjectProtocol?

    /// true once macOS has told us the window is fully hidden behind other windows / a full-screen app.
    var covered: Bool { occlusionKnown && !occlusionState.contains(.visible) }

    init(screen: NSScreen, store: SettingsStore) {
        let bd = BackdropModel()
        backdrop = bd
        widgets = NSHostingView(rootView: WidgetLayerView(store: store, backdrop: bd))
        modsBG = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .background, backdrop: bd))
        modsMid = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .middle, backdrop: bd))
        modsTop = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .top, backdrop: bd))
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
        // Order matters: back -> background mods -> widgets -> mods (behind subject) -> front -> mods (in front)
        for v in [back, modsBG, widgets, modsMid, front, modsTop] as [NSView] {
            v.frame = container.bounds
            v.autoresizingMask = [.width, .height]
            container.addSubview(v)
        }
        contentView = container
        setFrame(screen.frame, display: true)
        applyVisibility(store)
        bd.attach(self)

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
        front.isHidden = store.frontVideoURL == nil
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
    private var current: [String: OptimizedVideo] = [:]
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
        Publishers.CombineLatest3(store.$frontVideoURL, store.$frontKey, store.$keyAmount)
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] u, k, a in
                self?.resolveFront(u, key: k, amount: a, perf: store.perf)
            }.store(in: &bag)

        // Any settings change: refresh which layers are visible (after the change has landed).
        store.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self = self else { return }
            self.windows.forEach { $0.applyVisibility(self.store) }
            let perf = self.store.perf
            if perf != self.lastPerf {
                let reencode = perf.quality != self.lastPerf.quality || perf.codec != self.lastPerf.codec
                let tint = perf.tintSyncSeconds != self.lastPerf.tintSyncSeconds
                if perf.glassFeedSeconds != self.lastPerf.glassFeedSeconds { self.windows.forEach { $0.backdrop.restartTimer() } }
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
        resolveFront(store.frontVideoURL, key: store.frontKey, amount: store.keyAmount, perf: store.perf)
    }

    private func resolveBack(_ u: URL?, perf: PerfSettings, force: Bool = false) {
        guard let u = u else {
            VideoOptimizer.shared.cancel(role: "back")
            current["back"] = nil
            windows.forEach { $0.back.load(nil) }
            DesktopSync.shared.apply(video: nil)
            Self.activeFiles = current.values.map { $0.url }
            return
        }
        DesktopSync.shared.apply(video: u)
        // The previous video keeps playing while a new one is being optimized.
        VideoOptimizer.shared.resolve(url: u, role: "back", isForeground: false, key: "none", amount: 0, perf: perf, force: force) { [weak self] r in
            guard let self = self else { return }
            self.current["back"] = r
            self.windows.forEach { $0.back.load(r.url); $0.backdrop.invalidate() }
            Self.activeFiles = self.current.values.map { $0.url }
            if force { VideoOptimizer.shared.clearCache(keeping: Set(Self.activeFiles)) }
        }
    }

    private func resolveFront(_ u: URL?, key: String, amount: Double, perf: PerfSettings, force: Bool = false) {
        guard let u = u else {
            VideoOptimizer.shared.cancel(role: "front")
            current["front"] = nil
            windows.forEach { $0.front.load(nil) }
            Self.activeFiles = current.values.map { $0.url }
            return
        }
        VideoOptimizer.shared.resolve(url: u, role: "front", isForeground: true, key: key, amount: amount, perf: perf, force: force) { [weak self] r in
            guard let self = self else { return }
            self.current["front"] = r
            // baked: the key is already in the file's alpha channel; otherwise fall back to the live filter
            self.windows.forEach { $0.front.load(r.url, key: r.baked ? "none" : key, amount: amount) }
            Self.activeFiles = self.current.values.map { $0.url }
            if force { VideoOptimizer.shared.clearCache(keeping: Set(Self.activeFiles)) }
        }
    }

    /// Settings > Performance > "Re-optimize": encodes the current videos again; the old files are removed afterwards.
    func reoptimizeAll() {
        resolveBack(store.backVideoURL, perf: store.perf, force: true)
        resolveFront(store.frontVideoURL, key: store.frontKey, amount: store.keyAmount, perf: store.perf, force: true)
    }

    // MARK: windows

    func rebuild() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { WallpaperWindow(screen: $0, store: store) }
        for w in windows {
            w.onOcclusion = { [weak self] in self?.scheduleRefresh() }
            if let b = current["back"] { w.back.load(b.url) }
            if let f = current["front"] { w.front.load(f.url, key: f.baked ? "none" : store.frontKey, amount: store.keyAmount) }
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
            w.front.setPaused(p)
            if !p { anyPlaying = true }
        }
        // mods see `vw.paused`, and the background timers stand down too
        SystemMonitor.shared.paused = !anyPlaying
        DesktopSync.shared.paused = !anyPlaying
    }
}
