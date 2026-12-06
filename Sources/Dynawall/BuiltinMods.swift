// Dynawall · by Neoblizz7x
// Built-in mods are pure native (see PlayerCardMod.swift and NativeBuiltinMods.swift).
// This file only seeds lightweight manifests so ModLibrary / settings
// still list them; no HTML/JS is written.

import Foundation

extension ModLibrary {
    /// Ensures the built-in native mods (Player Card, Neon Clock, Ports Inspector) appear in the library list
    /// and removes the ones that no longer ship (Lyrics, Particles, Audio Visualizer).
    func installBuiltins() {
        let fm = FileManager.default
        let gone = Set(BuiltinMods.retiredIDs)
        for id in gone { try? fm.removeItem(at: modsDir.appendingPathComponent(id, isDirectory: true)) }
        if SettingsStore.shared.mods.contains(where: { gone.contains($0.modID) }) {
            SettingsStore.shared.mods.removeAll { gone.contains($0.modID) }
        }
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
    /// Built-ins of older versions that no longer ship. They are removed from the library and from the
    /// active list the next time Dynawall starts.
    static let retiredIDs = ["vw.lyrics-view", "vw.particle-field", "vw.audio-visualizer"]

    static var manifests: [ModManifest] {
        [
            ModManifest(
                id: PlayerCardMod.id, name: "Player Card", author: "Neoblizz7x",
                version: "3.0",
                description: "Now-playing card: timeline (straight or wave), time, lyrics, frosted text, audio visualizer.",
                width: Double(PlayerCardMod.defaultSize.width), height: Double(PlayerCardMod.defaultSize.height),
                permissions: ["media", "audio"],
                options: PlayerCardMod.optionsSchema.map(\.asOption)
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
