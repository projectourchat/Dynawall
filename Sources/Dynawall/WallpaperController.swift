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

    /// Playback position inside the current loop, used to grab the frame that is on screen right now.
    var currentSeconds: Double {
        let t = player?.currentTime().seconds ?? 0
        return t.isFinite ? max(0, t) : 0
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

    override var isOpaque: Bool { false }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }

    /// key: "none" uses the file's own alpha; "black" / "green" / "blue" key that colour out.
    func load(_ url: URL?, key: String = "none", amount: Double = 0.5) {
        player?.pause()
        looper = nil
        player = nil
        playerLayer.player = nil
        currentURL = url
        guard let url = url else { return }
        let p = AVQueuePlayer()
        p.isMuted = true
        let item = VideoKey.makeItem(url: url, key: key, amount: amount)
        looper = AVPlayerLooper(player: p, templateItem: item)
        player = p
        playerLayer.player = p
        p.play()
    }

    func setPaused(_ paused: Bool) {
        if paused { player?.pause() } else { player?.play() }
    }
}

/// One borderless window per screen, pinned at desktop level
/// (above the system wallpaper, below desktop icons).
final class WallpaperWindow: NSWindow {
    let back = LoopingVideoView()
    let front = LoopingVideoView()
    let screenRef: NSScreen
    let widgets: NSHostingView<WidgetLayerView>
    let modsBG: NSHostingView<ModLayerView>
    let modsMid: NSHostingView<ModLayerView>
    let modsTop: NSHostingView<ModLayerView>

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
        // Order matters: back -> background mods -> widgets -> mods (behind subject) -> front -> mods (in front)
        for v in [back, modsBG, widgets, modsMid, front, modsTop] as [NSView] {
            v.frame = container.bounds
            v.autoresizingMask = [.width, .height]
            container.addSubview(v)
        }
        contentView = container
        setFrame(screen.frame, display: true)

        back.load(store.backVideoURL)
        front.load(store.frontVideoURL, key: store.frontKey, amount: store.keyAmount)
    }

    /// Borderless windows are normally pushed below the menu bar; keep the full screen frame instead.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class WallpaperController {
    private let store: SettingsStore
    private var windows: [WallpaperWindow] = []
    private var bag = Set<AnyCancellable>()
    private(set) var paused = false

    init(store: SettingsStore) {
        self.store = store
        rebuild()

        store.$backVideoURL.dropFirst().sink { [weak self] u in
            self?.windows.forEach { $0.back.load(u) }
            DesktopSync.shared.apply(video: u)
        }.store(in: &bag)
        Publishers.CombineLatest3(store.$frontVideoURL, store.$frontKey, store.$keyAmount)
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] u, k, a in
                self?.windows.forEach { $0.front.load(u, key: k, amount: a) }
            }.store(in: &bag)

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in self?.rebuild() }
    }

    func rebuild() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { WallpaperWindow(screen: $0, store: store) }
        windows.forEach { $0.orderBack(nil) }
        setPaused(paused)
        // keep the menu bar tint in step with the wallpaper (also covers screens being plugged in)
        DesktopSync.shared.apply(video: store.backVideoURL, force: true)
        DesktopSync.shared.startLive { [weak self] in self?.windows ?? [] }
    }

    func setPaused(_ p: Bool) {
        paused = p
        SystemMonitor.shared.paused = p
        windows.forEach { $0.back.setPaused(p); $0.front.setPaused(p) }
        DesktopSync.shared.paused = p
    }
}
