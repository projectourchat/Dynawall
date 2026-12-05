// Dynawall · by Neoblizz7x
import Foundation

/// One-time move from the VideoWallpaper names (support folder and saved settings) to Dynawall.
enum Migration {
    static func run() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let old = base.appendingPathComponent("VideoWallpaper", isDirectory: true)
        let new = base.appendingPathComponent("Dynawall", isDirectory: true)
        if fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: new.path) {
            try? fm.moveItem(at: old, to: new)
        }

        let defaults = UserDefaults.standard
        if defaults.data(forKey: "settings.v1") == nil,
           let prev = defaults.persistentDomain(forName: "com.example.VideoWallpaper") {
            for (k, v) in prev { defaults.set(v, forKey: k) }
        }
    }
}
