// Dynawall · by Neoblizz7x
// Built-in mods are now pure native (see NativeBuiltinMods.swift).
// This file only seeds lightweight manifests so ModLibrary / settings
// still list them; no HTML/JS is written.

import Foundation

extension ModLibrary {
    /// Ensures the six native built-in mods appear in the library list.
    func installBuiltins() {
        let fm = FileManager.default
        for m in BuiltinMods.manifests {
            let dir = modsDir.appendingPathComponent(m.id, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(m) {
                try? data.write(to: dir.appendingPathComponent("manifest.json"))
            }
            // Remove any leftover web assets from previous versions
            for name in ["index.html", "index.js", "style.css", "app.js"] {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
        }
        reload()
    }
}

enum BuiltinMods {
    static var manifests: [ModManifest] {
        [
            ModManifest(
                id: "vw.player-card", name: "Player Card", author: "Neoblizz7x",
                version: "2.0", description: "Native now-playing card with system glass.",
                width: 360, height: 120, permissions: ["media"],
                options: [
                    ModOption(id: "compact", label: "Compact", type: "bool", def: .b(false)),
                    ModOption(id: "hideIdle", label: "Hide when idle", type: "bool", def: .b(true)),
                    ModOption(id: "accent", label: "Accent", type: "color", def: .s("#FFFFFF"))
                ]
            ),
            ModManifest(
                id: "vw.lyrics-view", name: "Lyrics", author: "Neoblizz7x",
                version: "2.0", description: "Native synced lyrics with vibrancy.",
                width: 480, height: 200, permissions: ["media"],
                options: [
                    ModOption(id: "accent", label: "Active color", type: "color", def: .s("#FFFFFF")),
                    ModOption(id: "dim", label: "Dim others", type: "number", def: .n(0.35), min: 0, max: 1)
                ]
            ),
            ModManifest(
                id: "vw.neon-hud-clock", name: "Neon Clock", author: "Neoblizz7x",
                version: "2.0", description: "High-contrast glowing clock on system glass.",
                width: 320, height: 100,
                options: [
                    ModOption(id: "format", label: "Format", type: "text", def: .s("HH:mm:ss")),
                    ModOption(id: "glow", label: "Glow", type: "number", def: .n(0.7), min: 0, max: 1),
                    ModOption(id: "color", label: "Color", type: "color", def: .s("#A0E0FF"))
                ]
            ),
            ModManifest(
                id: "vw.particle-field", name: "Particles", author: "Neoblizz7x",
                version: "2.0", description: "Lightweight particle field at 60 fps.",
                width: 500, height: 400,
                options: [
                    ModOption(id: "count", label: "Count", type: "number", def: .n(60), min: 10, max: 200),
                    ModOption(id: "speed", label: "Speed", type: "number", def: .n(1), min: 0.2, max: 3),
                    ModOption(id: "color", label: "Color", type: "color", def: .s("#88CCFF"))
                ]
            ),
            ModManifest(
                id: "vw.audio-visualizer", name: "Audio Visualizer", author: "Neoblizz7x",
                version: "2.0", description: "Real-time FFT visualizer with system glass.",
                width: 480, height: 160, permissions: ["audio"],
                options: [
                    ModOption(id: "style", label: "Style", type: "text", def: .s("bars")),
                    ModOption(id: "color", label: "Color", type: "color", def: .s("#5CE1FF")),
                    ModOption(id: "mirror", label: "Mirror", type: "bool", def: .b(true))
                ]
            ),
            ModManifest(
                id: "dy.ports-inspector", name: "Ports Inspector", author: "Neoblizz7x",
                version: "2.0", description: "Native listening-ports dashboard.",
                width: 420, height: 280, permissions: ["systemMetrics"],
                options: [
                    ModOption(id: "refresh", label: "Refresh (s)", type: "number", def: .n(2), min: 1, max: 10)
                ]
            )
        ]
    }
}

// Convenience memberwise init for ModManifest
extension ModManifest {
    init(id: String, name: String, author: String? = nil, version: String? = nil,
         description: String? = nil, width: Double? = nil, height: Double? = nil,
         permissions: [String]? = nil, options: [ModOption]? = nil) {
        self.id = id
        self.name = name
        self.author = author
        self.version = version
        self.description = description
        self.entry = nil
        self.width = width
        self.height = height
        self.permissions = permissions
        self.fill = nil
        self.options = options
        self.fonts = nil
        self.glass = nil
        self.rotation = nil
    }
}
