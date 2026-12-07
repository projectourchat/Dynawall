// Dynawall · by Neoblizz7x
// Developer tools for .dymod mods: live reload, linking a working folder, starter templates, console.

import SwiftUI
import AppKit

extension ModLibrary {
    /// Level of the scripting API this build offers (dy.apiVersion). A mod can require a minimum with "api" in manifest.json.
    static let apiLevel = 4

    private static var devTimer: Timer?

    /// A number that changes when any file inside the mod's folder is added, removed or edited.
    static func stamp(of dir: URL) -> Double {
        let real = dir.resolvingSymlinksInPath()
        var latest = 0.0
        var n = 0
        if let en = FileManager.default.enumerator(at: real, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let u as URL in en {
                n += 1
                if n > 400 { break }
                if let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                    latest = max(latest, d.timeIntervalSince1970)
                }
            }
        }
        return latest * 1000 + Double(n)
    }

    /// Developer mode: once a second, reload any mod whose files changed (a running mod restarts by itself).
    var devMode: Bool {
        get { UserDefaults.standard.bool(forKey: "dy.devMode") }
        set {
            UserDefaults.standard.set(newValue, forKey: "dy.devMode")
            updateWatcher()
        }
    }

    func updateWatcher() {
        ModLibrary.devTimer?.invalidate()
        ModLibrary.devTimer = nil
        guard devMode else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.mods.contains(where: { ModLibrary.stamp(of: $0.dir) != $0.stamp }) { self.reload() }
        }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        ModLibrary.devTimer = t
    }

    func isLinked(_ mod: InstalledMod) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: mod.dir.path)) != nil
    }

    /// Makes a working folder show up as an installed mod without copying it, so edits apply live.
    func link(folder: URL) -> Result<ModManifest, ModError> {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              let m = try? JSONDecoder().decode(ModManifest.self, from: data) else {
            return .failure(.msg("That folder has no valid manifest.json"))
        }
        guard m.id.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$", options: .regularExpression) != nil else {
            return .failure(.msg("Invalid mod id (use letters, digits, . _ -)"))
        }
        if NativeModRegistry.shared.lookup(m.id) != nil {
            return .failure(.msg("The id '\(m.id)' belongs to a built-in mod."))
        }
        let dest = modsDir.appendingPathComponent(m.id)
        if (try? fm.destinationOfSymbolicLink(atPath: dest.path)) != nil {
            try? fm.removeItem(at: dest)
        } else if fm.fileExists(atPath: dest.path) {
            return .failure(.msg("A mod with the id '\(m.id)' is already installed. Delete it first."))
        }
        do { try fm.createSymbolicLink(at: dest, withDestinationURL: folder) }
        catch { return .failure(.msg(error.localizedDescription)) }
        reload()
        return .success(m)
    }
}

// MARK: - Starter templates

enum ModTemplates {
    static var names: [String] { ModEmbedded.templates.keys.sorted() }

    static func create(template: String, id: String, name: String, in parent: URL) -> Result<URL, ModError> {
        guard let files = ModEmbedded.templates[template] else { return .failure(.msg("Unknown template")) }
        guard id.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$", options: .regularExpression) != nil else {
            return .failure(.msg("Invalid mod id (use letters, digits, . _ -)"))
        }
        let cleanName = name.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\\", with: "")
        let dir = parent.appendingPathComponent(id, isDirectory: true)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: dir.path) else { return .failure(.msg("A folder named '\(id)' already exists there")) }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (file, text) in files {
                let body = text.replacingOccurrences(of: "{{id}}", with: id)
                    .replacingOccurrences(of: "{{name}}", with: cleanName.isEmpty ? id : cleanName)
                try body.write(to: dir.appendingPathComponent(file), atomically: true, encoding: .utf8)
            }
            // editor autocomplete for main.js (VS Code reads dy.d.ts through jsconfig.json)
            try ModEmbedded.typings.write(to: dir.appendingPathComponent("dy.d.ts"), atomically: true, encoding: .utf8)
            let jsconfig = "{\"compilerOptions\":{\"checkJs\":true,\"target\":\"ES2020\",\"lib\":[\"ES2020\"],\"noEmit\":true},\"include\":[\"*.js\",\"dy.d.ts\"]}\n"
            try jsconfig.write(to: dir.appendingPathComponent("jsconfig.json"), atomically: true, encoding: .utf8)
        } catch {
            return .failure(.msg(error.localizedDescription))
        }
        return .success(dir)
    }
}

// MARK: - Developer tab

struct ModDevView: View {
    @ObservedObject var library = ModLibrary.shared
    @ObservedObject var console = ModConsole.shared
    @State private var devMode = ModLibrary.shared.devMode
    @State private var filter = ""
    @State private var template = ModTemplates.names.first ?? "clock"
    @State private var newID = "my.first-mod"
    @State private var newName = "My First Mod"
    @State private var message = ""
    @State private var showMessage = false

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GroupBox(label: Text("Live development").font(.headline)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Developer mode (reload mods when their files change)", isOn: Binding(
                            get: { devMode },
                            set: { devMode = $0; library.devMode = $0 }))
                        Text("Link a working folder and edit scene.json / main.js in any editor: the wallpaper updates within a second. Mods can print with console.log, and errors show in the console below.")
                            .font(.caption).foregroundColor(.secondary)
                        HStack {
                            Button("Link a mod folder…", action: linkFolder)
                            Button("Reload all") { library.reload() }
                        }
                        ForEach(library.mods.filter { library.isLinked($0) }) { mod in
                            HStack {
                                Text("\(mod.manifest.name)  ·  linked").font(.callout)
                                Spacer()
                                Button("Reveal") {
                                    NSWorkspace.shared.activateFileViewerSelecting([mod.dir.resolvingSymlinksInPath()])
                                }
                                Button("Unlink") { library.delete(mod) }
                            }
                        }
                    }.padding(6)
                }

                GroupBox(label: Text("New mod").font(.headline)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Template", selection: $template) {
                            ForEach(ModTemplates.names, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                        TextField("Id (letters, digits, . _ -)", text: $newID)
                        TextField("Name", text: $newName)
                        Button("Create in folder…", action: createMod)
                        Text("Creates the mod, links it, and adds editor typings (dy.d.ts) so VS Code autocompletes the dy API.")
                            .font(.caption).foregroundColor(.secondary)
                    }.padding(6)
                }

                GroupBox(label: HStack {
                    Text("Console").font(.headline)
                    Spacer()
                    Button("Clear") { console.clear() }
                }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Mod", selection: $filter) {
                            Text("All mods").tag("")
                            ForEach(library.mods) { Text($0.manifest.name).tag($0.id) }
                        }
                        let shown = Array(console.entries.filter { filter.isEmpty || $0.modID == filter }.suffix(150))
                        if shown.isEmpty {
                            Text("Nothing yet.").font(.caption).foregroundColor(.secondary)
                        }
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(shown) { e in
                                Text("\(ModDevView.timeFormat.string(from: e.date))  [\(e.modID)]  \(e.text)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(e.level == "error" ? .red : (e.level == "warn" ? .orange : .primary))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.padding(6)
                }
            }.padding(20)
        }
        .alert(isPresented: $showMessage) { Alert(title: Text(message)) }
    }

    private func linkFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = "Choose a mod folder (it contains manifest.json)"
        guard p.runModal() == .OK, let u = p.url else { return }
        switch library.link(folder: u) {
        case .success(let m): message = "Linked \(m.name). Add it from Settings > Mods."
        case .failure(let e): message = e.localizedDescription
        }
        showMessage = true
    }

    private func createMod() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Create here"
        p.message = "Choose where the mod's folder should be created"
        guard p.runModal() == .OK, let parent = p.url else { return }
        switch ModTemplates.create(template: template, id: newID, name: newName, in: parent) {
        case .success(let dir):
            switch library.link(folder: dir) {
            case .success: message = "Created and linked \(dir.lastPathComponent). Add it from Settings > Mods, then edit its files."
            case .failure(let e): message = "Created, but linking failed: \(e.localizedDescription)"
            }
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        case .failure(let e):
            message = e.localizedDescription
        }
        showMessage = true
    }
}
