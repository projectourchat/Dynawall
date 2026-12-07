// Dynawall · by Neoblizz7x
import Foundation
import AppKit

enum Scalar: Codable, Equatable {
    case s(String), n(Double), b(Bool)
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let v = try? c.decode(Bool.self) { self = .b(v) }
        else if let v = try? c.decode(Double.self) { self = .n(v) }
        else { self = .s(try c.decode(String.self)) }
    }
    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self {
        case .s(let v): try c.encode(v)
        case .n(let v): try c.encode(v)
        case .b(let v): try c.encode(v)
        }
    }
    var any: Any {
        switch self {
        case .s(let v): return v
        case .n(let v): return v
        case .b(let v): return v
        }
    }
}

/// type: "color" | "number" | "bool" | "text" | "choice" | "font"
struct ModOption: Codable, Identifiable {
    var id: String
    var label: String?
    var type: String
    var def: Scalar?
    var min: Double?
    var max: Double?
    /// "choice" options: each entry is "value" or "value|Label shown in Settings".
    var choices: [String]?
    /// Only show this option when the condition holds. "key=value" (or just "key" for a true toggle);
    /// "a=1&b=2" = all of them, "a=1|b=2" = any of them.
    var showIf: String?
    /// Heading in Settings. Options after it without their own section stay under it.
    var section: String?
    var defaultValue: Scalar { def ?? .s("") }
    enum CodingKeys: String, CodingKey { case id, label, type, def = "default", min, max, choices, showIf, section }
}

/// 3D rotation of a mod, in degrees. Kept for settings compatibility; native mods may ignore rotation.
struct ModRotation: Codable, Equatable {
    var x: Double = 0               // tilt around the horizontal axis (top edge away from you when positive)
    var y: Double = 0               // turn around the vertical axis
    var z: Double = 0               // spin in the plane of the screen (clockwise when positive)
    var perspective: Double = 1000  // px; smaller = stronger 3D
    var room: Double = 0            // extra px on every side, on top of the automatic margin (0 = automatic only)
    var mode: String = "app"        // "app": Dynawall rotates the page. "mod": the mod rotates itself (it reads dy.rotation); Dynawall only gives it room.

    init() {}
    enum CodingKeys: String, CodingKey { case x, y, z, perspective, room, mode }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        z = try c.decodeIfPresent(Double.self, forKey: .z) ?? 0
        perspective = min(5000, max(100, try c.decodeIfPresent(Double.self, forKey: .perspective) ?? 1000))
        room = max(0, try c.decodeIfPresent(Double.self, forKey: .room) ?? 0)
        mode = (try c.decodeIfPresent(String.self, forKey: .mode)) == "mod" ? "mod" : "app"
    }

    var isActive: Bool { x != 0 || y != 0 || z != 0 }

    /// Extra space on every side of a w x h mod. A rectangle turned about its centre always fits in a circle of its
    /// diagonal; tilting in 3D with perspective can make the near edge bigger, so it gets a further 35 %.
    func margin(w: Double, h: Double) -> Double {
        var auto = 0.0
        if isActive {
            let k = (x != 0 || y != 0) ? 1.35 : 1.0
            auto = max(0, (hypot(w, h) * k - min(w, h)) / 2)
        }
        return min(1500, max(room, auto))
    }
}

struct ModManifest: Codable {
    var id: String
    var name: String
    var author: String?
    var version: String?
    var description: String?
    var entry: String?
    var width: Double?
    var height: Double?
    var permissions: [String]?
    var fill: Bool?
    var options: [ModOption]?
    var fonts: [String]?          // font families the mod wants (the app offers to import missing ones)
    var glass: GlassConfig?       // optional default glass look, an object or just a style name
    /// API 5: preferred renderer for this mod (inherit | system | liquid | none).
    var glassRenderer: GlassRendererPreference? = nil
    var glow: ModGlow?            // optional default Deep Glow look for the whole mod: true, a preset name or an object (api 4)
    var rotation: ModRotation?    // optional default rotation / room for rotation
    // Scene mods (.dymod without Swift): "kind": "scene" draws scene.json and/or runs main.js. See docs/MOD_SDK.md.
    var kind: String?             // "scene" for scene mods; nil for the built-in native mods
    var scene: String?            // scene file, default "scene.json"
    var script: String?           // JavaScript file, default "main.js"
    var tick: Double?             // updates per second (default 1; 0 = only when data changes; capped by Settings > Performance)
    var api: Int?                 // runtime API level (4 = glow, 5 = materials / glassRenderer)
    var homepage: String?
    var license: String?
}

struct InstalledMod: Identifiable {
    let manifest: ModManifest
    let dir: URL
    /// Changes whenever a file of the mod changes, so a running mod restarts after an update / live edit.
    var stamp: Double = 0
    var id: String { manifest.id }
    var isScene: Bool { manifest.kind == "scene" }
    var entryURL: URL { dir.appendingPathComponent(manifest.entry ?? "index.html") }
}

enum ModLayer: String, Codable, CaseIterable, Identifiable {
    case background, middle, top
    var id: String { rawValue }
    var title: String {
        switch self {
        case .background: return "Background"
        case .middle: return "Behind subject"
        case .top: return "In front"
        }
    }
}

struct ModInstance: Codable, Identifiable, Equatable {
    var id = UUID()
    var modID: String
    var layer: ModLayer = .middle
    var enabled: Bool = true
    var x: Double = 0.5
    var y: Double = 0.5
    var w: Double = 420
    var h: Double = 320
    var opacity: Double = 1
    var options: [String: Scalar] = [:]
    var fill: Bool? = nil
    var glass: GlassConfig? = nil
    /// Per-mod renderer override. nil / .inherit = follow global Glass Rendering setting.
    var glassRenderer: GlassRendererPreference? = nil
    var glow: ModGlow? = nil        // nil = use the manifest's default (Deep Glow)
    var rot: ModRotation? = nil     // nil = use the manifest's default
}

enum ModError: LocalizedError {
    case msg(String)
    var errorDescription: String? { if case .msg(let m) = self { return m }; return nil }
}

final class ModLibrary: ObservableObject {
    static let shared = ModLibrary()

    /// Mod packages are zip archives. New exports use .dymod; .vwmod (old VideoWallpaper) and plain .zip still import.
    static let exportExtension = "dymod"
    static let importExtensions = ["dymod", "vwmod", "zip"]
    @Published var mods: [InstalledMod] = []

    let modsDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Dynawall/Mods", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private init() { reload() }

    func mod(_ id: String) -> InstalledMod? { mods.first { $0.id == id } }

    func reload() {
        let fm = FileManager.default
        let kids = (try? fm.contentsOfDirectory(at: modsDir, includingPropertiesForKeys: nil)) ?? []
        var found: [InstalledMod] = []
        for dir in kids {
            let manifestFile = dir.appendingPathComponent("manifest.json")
            guard fm.fileExists(atPath: manifestFile.path) else { continue }
            let stamp = ModLibrary.stamp(of: dir)
            guard let data = try? Data(contentsOf: manifestFile),
                  let m = try? JSONDecoder().decode(ModManifest.self, from: data) else {
                ModConsole.shared.log(dir.lastPathComponent, "error", "manifest.json is invalid")
                if var old = mods.first(where: { $0.dir == dir }) { old.stamp = stamp; found.append(old) }   // keep the last good one while editing
                continue
            }
            found.append(InstalledMod(manifest: m, dir: dir, stamp: stamp))
        }
        mods = found.sorted { $0.manifest.name.lowercased() < $1.manifest.name.lowercased() }
    }

    func delete(_ mod: InstalledMod) {
        try? FileManager.default.removeItem(at: mod.dir)
        SettingsStore.shared.mods.removeAll { $0.modID == mod.id }
        reload()
    }

    /// Packs an installed mod into a .dymod file (a zip with manifest.json at its root).
    func export(_ mod: InstalledMod, to dest: URL) -> Result<Void, ModError> {
        let fm = FileManager.default
        try? fm.removeItem(at: dest)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = mod.dir
        p.arguments = ["-qr", dest.path, ".", "-x", ".DS_Store", "-x", "__MACOSX/*"]
        do { try p.run(); p.waitUntilExit() } catch { return .failure(.msg(error.localizedDescription)) }
        guard p.terminationStatus == 0, fm.fileExists(atPath: dest.path) else { return .failure(.msg("Could not create the .dymod file")) }
        return .success(())
    }

    /// Accepts a .dymod / .vwmod / .zip archive or a folder containing manifest.json.
    func importMod(from src: URL) -> Result<ModManifest, ModError> {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: src.path, isDirectory: &isDir) else { return .failure(.msg("File not found")) }

        let tmp = fm.temporaryDirectory.appendingPathComponent("dymod-" + UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("m")
        do {
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            if isDir.boolValue {
                try fm.copyItem(at: src, to: root)
            } else {
                let size = (try? fm.attributesOfItem(atPath: src.path)[.size] as? Int) ?? 0
                if size > 100_000_000 { return .failure(.msg("The file is bigger than 100 MB")) }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                p.arguments = ["-q", "-o", src.path, "-d", root.path]
                try p.run(); p.waitUntilExit()
                guard p.terminationStatus == 0 else { return .failure(.msg("Could not unzip the file")) }
            }
        } catch { return .failure(.msg(error.localizedDescription)) }

        // manifest may be in the root or inside a single top-level folder
        var modRoot = root
        if !fm.fileExists(atPath: root.appendingPathComponent("manifest.json").path) {
            let kids = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
                .filter { !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent != "__MACOSX" }
            if kids.count == 1 { modRoot = kids[0] }
        }
        guard let data = try? Data(contentsOf: modRoot.appendingPathComponent("manifest.json")),
              let m = try? JSONDecoder().decode(ModManifest.self, from: data) else {
            return .failure(.msg("manifest.json is missing or invalid"))
        }
        guard m.id.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$", options: .regularExpression) != nil else {
            return .failure(.msg("Invalid mod id (use letters, digits, . _ -)"))
        }
        if NativeModRegistry.shared.lookup(m.id) != nil {
            return .failure(.msg("The id '\(m.id)' belongs to a built-in mod. Pick another id."))
        }
        guard m.kind == "scene" else {
            return .failure(.msg("\"\(m.name)\" is an old HTML mod. Dynawall now draws mods natively, so it needs a scene (.dymod) version: add \"kind\": \"scene\" and a scene.json / main.js (see docs/MOD_SDK.md)."))
        }
        if let api = m.api, api > ModLibrary.apiLevel {
            return .failure(.msg("\"\(m.name)\" needs a newer Dynawall (mod API \(api), this app has \(ModLibrary.apiLevel))."))
        }
        let sceneName = m.scene ?? "scene.json", scriptName = m.script ?? "main.js"
        for n in [sceneName, scriptName] where n.contains("..") || n.hasPrefix("/") {
            return .failure(.msg("Invalid file name '\(n)' in manifest.json"))
        }
        guard fm.fileExists(atPath: modRoot.appendingPathComponent(sceneName).path)
                || fm.fileExists(atPath: modRoot.appendingPathComponent(scriptName).path) else {
            return .failure(.msg("A scene mod needs \(sceneName) or \(scriptName)"))
        }

        // strip symlinks so a mod can't point outside its own folder
        if let en = fm.enumerator(at: modRoot, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            for case let u as URL in en {
                if (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                    try? fm.removeItem(at: u)
                }
            }
        }

        // a hostile archive must not fill the disk or reach outside its own folder
        var total: Int64 = 0, count = 0
        let rootPath = modRoot.resolvingSymlinksInPath().standardizedFileURL.path
        if let en = fm.enumerator(at: modRoot, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let u as URL in en {
                count += 1
                total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                if !u.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(rootPath) {
                    return .failure(.msg("The mod contains files outside its own folder"))
                }
                if count > 5000 || total > 200_000_000 {
                    return .failure(.msg("The mod is too large (limit: 5000 files, 200 MB)"))
                }
            }
        }

        if m.permissions?.contains("network") == true {
            let a = NSAlert()
            a.messageText = "\"\(m.name)\" requests network access"
            a.informativeText = "This mod can load content from the internet. Only allow this for mods you trust."
            a.addButton(withTitle: "Allow & Import")
            a.addButton(withTitle: "Cancel")
            if a.runModal() != .alertFirstButtonReturn { return .failure(.msg("Import cancelled")) }
        }

        if m.permissions?.contains("media.control") == true {
            let a = NSAlert()
            a.messageText = "\"\(m.name)\" wants to control media playback"
            a.informativeText = "This mod can play, pause, skip and seek the music or video that is playing (Apple Music, Spotify, YouTube). Only allow this for mods you trust."
            a.addButton(withTitle: "Allow & Import")
            a.addButton(withTitle: "Cancel")
            if a.runModal() != .alertFirstButtonReturn { return .failure(.msg("Import cancelled")) }
        }

        let asks: [(String, String, String)] = [
            ("lyrics.write", "wants to change the lyrics",
             "This mod can supply lyrics for the song that is playing and change the lyrics timing, which every mod and Settings > Media then use. Only allow this for mods you trust."),
            ("bus", "wants to talk to other mods",
             "This mod can send and receive messages to and from your other mods. Only allow this for mods you trust."),
            ("apps", "wants to see your apps",
             "This mod can see which apps are installed and running, which one is in front, their icons and (if you allow Accessibility) their Dock badges such as unread counts. It cannot read messages or content. Only allow this for mods you trust."),
            ("apps.control", "wants to open and hide apps",
             "This mod can open apps and hide them. Only allow this for mods you trust.")
        ]
        for (perm, title, text) in asks where m.permissions?.contains(perm) == true {
            let a = NSAlert()
            a.messageText = "\"\(m.name)\" \(title)"
            a.informativeText = text
            a.addButton(withTitle: "Allow & Import")
            a.addButton(withTitle: "Cancel")
            if a.runModal() != .alertFirstButtonReturn { return .failure(.msg("Import cancelled")) }
        }

        let dest = modsDir.appendingPathComponent(m.id)
        if (try? fm.destinationOfSymbolicLink(atPath: dest.path)) != nil {
            return .failure(.msg("\"\(m.name)\" is linked for development. Unlink it (Developer tab) before importing a packed copy."))
        }
        do {
            try? fm.removeItem(at: dest)
            try fm.copyItem(at: modRoot, to: dest)
        } catch { return .failure(.msg(error.localizedDescription)) }
        reload()
        let missing = (m.fonts ?? []).filter { !FontLibrary.shared.isAvailable($0) }
        if !missing.isEmpty {
            DispatchQueue.main.async { FontLibrary.shared.promptImport(missing: missing, modName: m.name) }
        }
        return .success(m)
    }
}
