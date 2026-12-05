// Dynawall · by Neoblizz7x
import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var controller: WallpaperController!
    private var settingsWindow: NSWindow?
    private let pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "p")

    func applicationDidFinishLaunching(_ notification: Notification) {
        FontLibrary.shared.reload()
        ModLibrary.shared.installBuiltins()
        controller = WallpaperController(store: .shared)
        AudioController.shared.start(store: .shared)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "film", accessibilityDescription: "Dynawall")

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "About Dynawall", action: #selector(showAbout), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Mask Studio…", action: #selector(openMaskStudio), keyEquivalent: "m"))
        pauseItem.target = self
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        for (title, sel) in [("Play / Pause Media", #selector(mediaToggle)), ("Next Track", #selector(mediaNext)),
                             ("Previous Track", #selector(mediaPrevious))] {
            menu.addItem(NSMenuItem(title: title, action: sel, keyEquivalent: ""))
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.items.forEach { if $0.action != #selector(NSApplication.terminate(_:)) { $0.target = self } }
        statusItem.menu = menu

        openSettings()
    }

    func applicationWillTerminate(_ notification: Notification) {
        DesktopSync.shared.stop()
        DesktopSync.shared.restore()
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                             styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "Dynawall by Neoblizz7x"
            w.contentView = NSHostingView(rootView: SettingsView(store: .shared))
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Dynawall",
            .credits: NSAttributedString(string: "Created by Neoblizz7x")
        ])
    }

    @objc func openMaskStudio() {
        MaskStudioController.shared.show()
    }

    @objc func mediaToggle() { NowPlayingMonitor.shared.send(.toggle) }
    @objc func mediaNext() { NowPlayingMonitor.shared.send(.next) }
    @objc func mediaPrevious() { NowPlayingMonitor.shared.send(.previous) }

    @objc func togglePause() {
        controller.setPaused(!controller.paused)
        pauseItem.title = controller.paused ? "Resume" : "Pause"
    }
}
