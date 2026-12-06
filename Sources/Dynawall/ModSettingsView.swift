// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    var body: some View {
        VStack(spacing: 0) {
        TabView {
            LayersSettingsView(store: store).tabItem { Text("Layers & Widgets") }
            PerformanceSettingsView(store: store).tabItem { Text("Performance") }
            ModsSettingsView(store: store).tabItem { Text("Mods") }
            FontsSettingsView().tabItem { Text("Fonts") }
            AudioSettingsView(store: store).tabItem { Text("Audio") }
            MediaSettingsView().tabItem { Text("Media") }
        }
            Text("Dynawall · by Neoblizz7x").font(.caption).foregroundColor(.secondary).padding(.vertical, 6)
        }
        .frame(minWidth: 540, minHeight: 640)
    }
}

struct ModsSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var library = ModLibrary.shared
    @State private var message = ""
    @State private var showMessage = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GroupBox(label: Text("Mod library").font(.headline)) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Button("Import mod…", action: pick)
                            Button("Open mods folder") { NSWorkspace.shared.open(library.modsDir) }
                            Button("Reload") { library.reload() }
                        }
                        Text("Drop a .dymod file (old .vwmod and .zip also work) or a folder anywhere on this tab.")
                            .font(.caption).foregroundColor(.secondary)
                        ForEach(library.mods) { mod in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(mod.manifest.name).bold()
                                    Text("\(mod.manifest.author ?? "unknown") · v\(mod.manifest.version ?? "1")")
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("Background") { add(mod, .background) }
                                Button("Behind") { add(mod, .middle) }
                                Button("Front") { add(mod, .top) }
                                Button("Export…") { export(mod) }
                                Button("Delete") { library.delete(mod) }
                            }
                        }
                    }.padding(6)
                }

                GroupBox(label: Text("Active mods").font(.headline)) {
                    VStack(alignment: .leading, spacing: 12) {
                        if store.mods.isEmpty {
                            Text("None yet. Add one from the library above.").foregroundColor(.secondary)
                        }
                        ForEach($store.mods) { $m in
                            ModInstanceRow(inst: $m, mod: library.mod(m.modID)) {
                                store.mods.removeAll { $0.id == m.id }
                            }
                            Divider()
                        }
                    }.padding(6)
                }
            }.padding(20)
        }
        .onDrop(of: ["public.file-url"], isTargeted: nil) { providers in
            for p in providers {
                p.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                    var url: URL?
                    if let d = item as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                    else if let u = item as? URL { url = u }
                    if let u = url { DispatchQueue.main.async { importURL(u) } }
                }
            }
            return true
        }
        .alert(isPresented: $showMessage) { Alert(title: Text(message)) }
    }

    private func pick() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ModLibrary.importExtensions
        p.canChooseDirectories = true
        p.canChooseFiles = true
        if p.runModal() == .OK, let u = p.url { importURL(u) }
    }

    private func importURL(_ u: URL) {
        if FontLibrary.exts.contains(u.pathExtension.lowercased()) {
            let r = FontLibrary.shared.importFonts(from: [u])
            message = r.added.isEmpty ? "Could not import that font" : "Imported font: " + r.added.joined(separator: ", ")
            showMessage = true
            return
        }
        switch library.importMod(from: u) {
        case .success(let m): message = "Imported \(m.name)"
        case .failure(let e): message = e.localizedDescription
        }
        showMessage = true
    }

    private func export(_ mod: InstalledMod) {
        let p = NSSavePanel()
        p.allowedFileTypes = [ModLibrary.exportExtension]
        p.nameFieldStringValue = mod.id + "." + ModLibrary.exportExtension
        guard p.runModal() == .OK, let u = p.url else { return }
        switch library.export(mod, to: u) {
        case .success: message = "Exported \(mod.manifest.name) to \(u.lastPathComponent)"
        case .failure(let e): message = e.localizedDescription
        }
        showMessage = true
    }

    private func add(_ mod: InstalledMod, _ layer: ModLayer) {
        var inst = ModInstance(modID: mod.id, layer: layer)
        if let w = mod.manifest.width { inst.w = w }
        if let h = mod.manifest.height { inst.h = h }
        inst.fill = mod.manifest.fill
        inst.glass = mod.manifest.glass
        store.mods.append(inst)
    }
}

/// One line per active mod: just its name and a button on the right that shows / hides its properties.
struct ModInstanceRow: View {
    @Binding var inst: ModInstance
    let mod: InstalledMod?
    var onRemove: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(mod?.manifest.name ?? "Missing mod: \(inst.modID)").font(.headline)
                Spacer()
                Button {
                    expanded.toggle()
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(expanded ? "Hide properties" : "Show properties")
            }
            if expanded {
                ModInstanceEditor(inst: $inst, mod: mod, onRemove: onRemove)
                    .padding(.leading, 4)
            }
        }
    }
}

struct ModInstanceEditor: View {
    @Binding var inst: ModInstance
    let mod: InstalledMod?
    var onRemove: () -> Void
    @ObservedObject var fontLib = FontLibrary.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Enabled", isOn: $inst.enabled)
                Spacer()
                Button("Remove", action: onRemove)
            }
            Picker("Layer", selection: $inst.layer) {
                ForEach(ModLayer.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(SegmentedPickerStyle())
            Toggle("Fill screen", isOn: Binding(get: { inst.fill ?? false }, set: { inst.fill = $0 }))
            if inst.fill != true {
                row("X", $inst.x, 0...1)
                row("Y", $inst.y, 0...1)
                row("Width", $inst.w, 60...2000)
                row("Height", $inst.h, 60...1400)
            }
            row("Opacity", $inst.opacity, 0.1...1)
            RotationControls(rot: $inst.rot, base: mod?.manifest.rotation)
            if let m = mod {
                let missing = (m.manifest.fonts ?? []).filter { !fontLib.isAvailable($0) }
                if !missing.isEmpty {
                    HStack {
                        Text("Missing fonts: " + missing.joined(separator: ", "))
                            .font(.caption).foregroundColor(.red)
                        Spacer()
                        Button("Import fonts…") { fontLib.pickAndImport() }
                    }
                }
            }
            GlassControls(glass: $inst.glass, defaultPadding: 0)
            if let opts = mod?.manifest.options, !opts.isEmpty {
                Text("Options").font(.subheadline).padding(.top, 4)
                ForEach(Array(visibleRows(opts).enumerated()), id: \.offset) { _, row in
                    if let h = row.header {
                        Text(h).font(.caption).bold().foregroundColor(.secondary).padding(.top, 6)
                    }
                    OptionControl(opt: row.opt, values: $inst.options)
                }
                if opts.contains(where: { $0.id == "showVisualizer" }) {
                    Text("The audio visualizer needs a source: Settings > Audio.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: option visibility

    private func text(of v: Scalar?) -> String {
        switch v {
        case .b(let b)?: return b ? "true" : "false"
        case .s(let s)?: return s
        case .n(let n)?: return n == n.rounded() ? String(Int(n)) : String(n)
        case nil: return ""
        }
    }

    /// `showIf`: "key" / "key=value", joined with "&" (all) and "|" (any).
    private func isVisible(_ o: ModOption, _ all: [ModOption]) -> Bool {
        guard let cond = o.showIf, !cond.isEmpty else { return true }
        return cond.split(separator: "|").contains { group in
            group.split(separator: "&").allSatisfy { clause in
                let parts = clause.split(separator: "=", maxSplits: 1).map(String.init)
                let key = parts[0].trimmingCharacters(in: .whitespaces)
                let want = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "true"
                let cur = inst.options[key] ?? all.first(where: { $0.id == key })?.def
                return text(of: cur) == want
            }
        }
    }

    /// The options to show, each with the section heading to print above it (when a new section starts).
    private func visibleRows(_ opts: [ModOption]) -> [(opt: ModOption, header: String?)] {
        var section: String? = nil
        var printed: String? = nil
        var out: [(opt: ModOption, header: String?)] = []
        for o in opts {
            if let s = o.section { section = s }
            guard isVisible(o, opts) else { continue }
            var header: String? = nil
            if section != printed { header = section; printed = section }
            out.append((opt: o, header: header))
        }
        return out
    }

    private func row(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        HStack { Text(label).frame(width: 60, alignment: .leading); Slider(value: v, in: r) }
    }
}

/// Settings controls generated from a mod's manifest options.
struct OptionControl: View {
    let opt: ModOption
    @Binding var values: [String: Scalar]

    private var current: Scalar { values[opt.id] ?? opt.defaultValue }
    private var label: String { opt.label ?? opt.id }

    private var str: Binding<String> {
        Binding(get: { if case .s(let v) = current { return v }; return "" },
                set: { values[opt.id] = .s($0) })
    }
    private var num: Binding<Double> {
        Binding(get: { if case .n(let v) = current { return v }; return 0 },
                set: { values[opt.id] = .n($0) })
    }
    @ObservedObject var fonts = FontLibrary.shared
    private var bool: Binding<Bool> {
        Binding(get: { if case .b(let v) = current { return v }; return false },
                set: { values[opt.id] = .b($0) })
    }

    var body: some View {
        switch opt.type {
        case "color":
            ColorPicker(label, selection: Binding(get: { Color(hex: str.wrappedValue) },
                                                  set: { str.wrappedValue = $0.hex }))
        case "number":
            HStack {
                Text(label).frame(width: 110, alignment: .leading)
                Slider(value: num, in: (opt.min ?? 0)...(opt.max ?? 100))
                Text(String(format: "%.1f", num.wrappedValue)).frame(width: 44)
            }
        case "bool":
            Toggle(label, isOn: bool)
        case "choice":
            let items = (opt.choices ?? []).map { c -> (value: String, title: String) in
                let p = c.split(separator: "|", maxSplits: 1).map(String.init)
                return (value: p[0], title: p.count > 1 ? p[1] : p[0].capitalized)
            }
            let picker = Picker(label, selection: str) {
                ForEach(items, id: \.value) { Text($0.title).tag($0.value) }
            }
            if items.count <= 3 {
                picker.pickerStyle(.segmented)
            } else {
                picker
            }
        case "font":
            HStack {
                FontPicker(title: label, systemLabel: "Mod default", selection: str)
                Button("Import…") { fonts.pickAndImport() }
            }
        default:
            TextField(label, text: str)
        }
    }
}
