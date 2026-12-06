// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit
import CoreText

struct FontFace {
    let family: String
    let weight: Int        // CSS weight 100...900
    let italic: Bool
}

struct ImportedFont: Identifiable {
    let file: URL
    let faces: [FontFace]
    var id: String { file.lastPathComponent }
    var families: [String] { Array(Set(faces.map { $0.family })).sorted() }
}

/// Fonts the user imported. They live in ~/Library/Application Support/Dynawall/Fonts, are registered with
/// the system for this app at every launch (so built-in widgets can use them), and are handed to mods as
/// @font-face rules (so web content can use them too).
final class FontLibrary: ObservableObject {
    static let shared = FontLibrary()
    static let exts: Set<String> = ["ttf", "otf", "ttc", "otc"]

    @Published private(set) var fonts: [ImportedFont] = []
    @Published private(set) var allFamilies: [String] = []

    let dir: URL
    private var b64: [URL: String] = [:]
    private var cssCache: [String: String] = [:]
    private var importedSet: Set<String> = []
    private var availableSet: Set<String> = []

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("Dynawall/Fonts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
    }

    // MARK: loading

    func reload() {
        let kids = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { Self.exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
        var list: [ImportedFont] = []
        for u in kids {
            var err: Unmanaged<CFError>?
            _ = CTFontManagerRegisterFontsForURL(u as CFURL, .process, &err)   // "already registered" is harmless
            err?.release()
            let faces = Self.readFaces(u)
            if !faces.isEmpty { list.append(ImportedFont(file: u, faces: faces)) }
        }
        fonts = list
        refreshFamilies()
    }

    private func refreshFamilies() {
        var set = Set(NSFontManager.shared.availableFontFamilies)
        for f in fonts { for fam in f.families { set.insert(fam) } }
        allFamilies = set.sorted { $0.lowercased() < $1.lowercased() }
        availableSet = Set(allFamilies.map { $0.lowercased() })
        importedSet = Set(fonts.flatMap { $0.faces.map { $0.family.lowercased() } })
        cssCache.removeAll()
    }

    private static func readFaces(_ u: URL) -> [FontFace] {
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor] else { return [] }
        return descs.compactMap { d in
            guard let fam = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String else { return nil }
            var w = 0.0
            var italic = false
            if let tr = CTFontDescriptorCopyAttribute(d, kCTFontTraitsAttribute) as? [String: Any] {
                w = (tr[kCTFontWeightTrait as String] as? NSNumber)?.doubleValue ?? 0
                if let sym = (tr[kCTFontSymbolicTrait as String] as? NSNumber)?.uint32Value {
                    italic = (sym & CTFontSymbolicTraits.traitItalic.rawValue) != 0
                }
            }
            return FontFace(family: fam, weight: cssWeight(w), italic: italic)
        }
    }

    private static func cssWeight(_ w: Double) -> Int {
        let table: [(Double, Int)] = [(-0.8, 100), (-0.6, 200), (-0.4, 300), (0, 400), (0.23, 500),
                                      (0.3, 600), (0.4, 700), (0.56, 800), (0.62, 900)]
        return table.min(by: { abs($0.0 - w) < abs($1.0 - w) })?.1 ?? 400
    }

    // MARK: import / delete

    /// Copies the files into the library. Returns the family names that were added and the files that failed.
    @discardableResult
    func importFonts(from urls: [URL]) -> (added: [String], failed: [String]) {
        let fm = FileManager.default
        var added: [String] = []
        var failed: [String] = []
        for src in urls {
            guard Self.exts.contains(src.pathExtension.lowercased()) else { failed.append(src.lastPathComponent); continue }
            let dest = dir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                _ = CTFontManagerUnregisterFontsForURL(dest as CFURL, .process, nil)
                try? fm.removeItem(at: dest)
                b64[dest] = nil
            }
            do { try fm.copyItem(at: src, to: dest) } catch { failed.append(src.lastPathComponent); continue }
            let faces = Self.readFaces(dest)
            if faces.isEmpty {
                try? fm.removeItem(at: dest)
                failed.append(src.lastPathComponent)
            } else {
                added.append(contentsOf: Set(faces.map { $0.family }))
            }
        }
        reload()
        return (Array(Set(added)).sorted(), failed)
    }

    func delete(_ font: ImportedFont) {
        _ = CTFontManagerUnregisterFontsForURL(font.file as CFURL, .process, nil)
        try? FileManager.default.removeItem(at: font.file)
        b64[font.file] = nil
        reload()
    }

    // MARK: queries

    func isImported(_ family: String) -> Bool {
        importedSet.contains(family.lowercased())
    }

    /// True if the family can be used right now (installed on the Mac, or imported here).
    func isAvailable(_ family: String) -> Bool {
        availableSet.contains(family.lowercased())
    }

    // MARK: web (mods)

    /// @font-face rules for the imported fonts among `families`. System-installed fonts need none.
    func webCSS(for families: [String]) -> String {
        let wanted = Set(families.map { $0.lowercased() })
        guard !wanted.isEmpty else { return "" }
        // The CSS holds the whole font file as base64, so build it once per set of families, not on every settings change.
        let cacheKey = wanted.sorted().joined(separator: ",")
        if let hit = cssCache[cacheKey] { return hit }
        var css = ""
        for f in fonts {
            let ext = f.file.pathExtension.lowercased()
            guard ext == "ttf" || ext == "otf" else { continue }      // CSS can't load collections
            let faces = f.faces.filter { wanted.contains($0.family.lowercased()) }
            guard !faces.isEmpty else { continue }
            if b64[f.file] == nil, let d = try? Data(contentsOf: f.file) { b64[f.file] = d.base64EncodedString() }
            guard let data = b64[f.file] else { continue }
            let mime = ext == "ttf" ? "font/ttf" : "font/otf"
            let fmt = ext == "ttf" ? "truetype" : "opentype"
            for face in faces.prefix(1) {          // one rule per file: a file holds one face for the web
                let fam = face.family.replacingOccurrences(of: "\"", with: "")
                css += "@font-face{font-family:\"\(fam)\";font-weight:\(face.weight);"
                css += "font-style:\(face.italic ? "italic" : "normal");"
                css += "src:url(data:\(mime);base64,\(data)) format(\"\(fmt)\");}\n"
            }
        }
        cssCache[cacheKey] = css
        return css
    }

    // MARK: UI helpers

    func pickAndImport() {
        let p = NSOpenPanel()
        p.allowedFileTypes = Array(Self.exts)
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.message = "Choose font files (.ttf, .otf, .ttc)"
        guard p.runModal() == .OK else { return }
        report(importFonts(from: p.urls))
    }

    /// Shown when a mod asks for fonts the user doesn't have yet.
    func promptImport(missing: [String], modName: String) {
        guard !missing.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "\"\(modName)\" uses fonts you don't have"
        a.informativeText = "Missing: " + missing.joined(separator: ", ")
            + ".\nImport the font files (.ttf / .otf) now. They are saved in the app and also work in other widgets and mods."
        a.addButton(withTitle: "Import fonts…")
        a.addButton(withTitle: "Later")
        if a.runModal() == .alertFirstButtonReturn { pickAndImport() }
    }

    func report(_ r: (added: [String], failed: [String])) {
        guard !r.failed.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "Some files could not be imported"
        a.informativeText = r.failed.joined(separator: "\n")
        a.runModal()
    }
}

/// SwiftUI font for a widget: the chosen family, or the system font when none is chosen.
func widgetFont(_ name: String?, size: CGFloat, weight: Font.Weight, design: Font.Design = .default) -> Font {
    if let n = name, !n.isEmpty { return .custom(n, size: size) }
    return .system(size: size, weight: weight, design: design)
}

/// Reads file URLs out of a drop.
func loadDroppedURLs(_ providers: [NSItemProvider], _ done: @escaping ([URL]) -> Void) {
    var urls: [URL] = []
    let group = DispatchGroup()
    for p in providers {
        group.enter()
        p.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
            DispatchQueue.main.async {
                if let d = item as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) { urls.append(u) }
                else if let u = item as? URL { urls.append(u) }
                group.leave()
            }
        }
    }
    group.notify(queue: .main) { done(urls) }
}

struct FontsSettingsView: View {
    @ObservedObject var library = FontLibrary.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GroupBox(label: Text("Imported fonts").font(.headline)) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Button("Import fonts…") { library.pickAndImport() }
                            Button("Open fonts folder") { NSWorkspace.shared.open(library.dir) }
                        }
                        Text("Drop .ttf / .otf / .ttc files anywhere on this tab. Imported fonts are saved, available to the built-in widgets (clock, date, text) and sent to every mod, so mods can use them by name.")
                            .font(.caption).foregroundColor(.secondary)
                        if library.fonts.isEmpty {
                            Text("No fonts imported yet.").foregroundColor(.secondary)
                        }
                        ForEach(library.fonts) { f in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(f.families.joined(separator: ", ")).bold()
                                        Text(f.file.lastPathComponent).font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button("Delete") { library.delete(f) }
                                }
                                if let fam = f.families.first {
                                    Text("The quick brown fox 0123456789")
                                        .font(.custom(fam, size: 22))
                                }
                            }
                            Divider()
                        }
                    }.padding(6)
                }

                GroupBox(label: Text("For mod authors").font(.headline)) {
                    Text("Add \"fonts\": [\"Family Name\"] to manifest.json and the app offers to import any that are missing. A \"font\" option (type: \"font\") gives the user a font picker. In the mod, use font-family: \"Family Name\" or vw.options.<id>; vw.fonts lists the imported families.")
                        .font(.caption).foregroundColor(.secondary).padding(6)
                }
            }.padding(20)
        }
        .onDrop(of: ["public.file-url"], isTargeted: nil) { providers in
            loadDroppedURLs(providers) { urls in library.report(library.importFonts(from: urls)) }
            return true
        }
    }
}

/// A light replacement for a Picker with hundreds of rows. A menu-style Picker builds (and re-diffs) every font row on
/// every settings change; this builds the list only while the popover is open.
struct FontPicker: View {
    let title: String
    let systemLabel: String
    @Binding var selection: String
    @ObservedObject var fonts = FontLibrary.shared
    @State private var open = false
    @State private var query = ""

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: { open = true }) {
                Text(selection.isEmpty ? systemLabel : selection).lineLimit(1)
            }
            .popover(isPresented: $open, arrowEdge: .bottom) { list }
        }
    }

    private var list: some View {
        VStack(spacing: 6) {
            TextField("Search fonts", text: $query).textFieldStyle(RoundedBorderTextFieldStyle())
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    row("", systemLabel)
                    ForEach(filtered, id: \.self) { f in row(f, fonts.isImported(f) ? "★ \(f)" : f) }
                }
            }
        }
        .padding(10)
        .frame(width: 260, height: 340)
    }

    private var filtered: [String] {
        query.isEmpty ? fonts.allFamilies : fonts.allFamilies.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    private func row(_ value: String, _ label: String) -> some View {
        Button(action: { selection = value; open = false }) {
            HStack {
                Text(label)
                Spacer()
                if selection == value { Image(systemName: "checkmark") }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 3).padding(.horizontal, 6)
        }
        .buttonStyle(PlainButtonStyle())
    }
}
