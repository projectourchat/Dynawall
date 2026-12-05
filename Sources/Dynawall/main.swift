// Dynawall · by Neoblizz7x
import AppKit

// Dynawall was called VideoWallpaper before. Bring the old data and settings across once.
Migration.run()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
