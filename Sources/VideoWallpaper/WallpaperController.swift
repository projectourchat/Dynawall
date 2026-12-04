import AppKit
import AVFoundation
import SwiftUI
import Combine

final class LoopingVideoView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.isOpaque = false
        playerLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(playerLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }

    func load(_ url: URL?) {
        player?.pause()
        looper = nil
        player = nil
        playerLayer.player = nil
        guard let url = url else { return }
        let p = AVQueuePlayer()
        p.isMuted = true
        looper = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: url))
        player = p
        playerLayer.player = p
        p.play()
    }

    func setPaused(_ paused: Bool) {
        paused ? player?.pause() : player?.play()
    }
}

/// One borderless window per screen, pinned at desktop level
/// (above the system wallpaper, below desktop icons).
final class WallpaperWindow: NSWindow {
    let back = LoopingVideoView()
    let front = LoopingVideoView()
    let widgets: NSHostingView<WidgetLayerView>
    let modsBG: NSHostingView<ModLayerView>
    let modsMid: NSHostingView<ModLayerView>
    let modsTop: NSHostingView<ModLayerView>

    init(screen: NSScreen, store: SettingsStore) {
        widgets = NSHostingView(rootView: WidgetLayerView(store: store))
        modsBG = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .background))
        modsMid = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .middle))
        modsTop = NSHostingView(rootView: ModLayerView(store: store, library: .shared, layer: .top))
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
        front.load(store.frontVideoURL)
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
        }.store(in: &bag)
        store.$frontVideoURL.dropFirst().sink { [weak self] u in
            self?.windows.forEach { $0.front.load(u) }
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
    }

    func setPaused(_ p: Bool) {
        paused = p
        SystemMonitor.shared.paused = p
        windows.forEach { $0.back.setPaused(p); $0.front.setPaused(p) }
    }
}
