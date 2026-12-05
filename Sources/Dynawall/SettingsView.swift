// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct LayersSettingsView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GroupBox(label: Text("Video layers").font(.headline)) {
                    VStack(alignment: .leading, spacing: 10) {
                        VideoPicker(title: "Background (bottom)", url: $store.backVideoURL)
                        VideoPicker(title: "Foreground (top, needs transparency)", url: $store.frontVideoURL)
                        ForegroundKeyControls(store: store)
                    }.padding(6)
                }

                GroupBox(label: Text("Widgets (between the layers)").font(.headline)) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            ForEach(WidgetKind.allCases) { k in
                                Button("+ \(k.title)") { store.widgets.append(WidgetItem(kind: k)) }
                            }
                        }
                        ForEach($store.widgets) { $w in
                            WidgetEditor(item: $w) {
                                store.widgets.removeAll { $0.id == w.id }
                            }
                            Divider()
                        }
                    }.padding(6)
                }
            }.padding(20)
        }
        .frame(minWidth: 480, minHeight: 560)
    }
}

struct VideoPicker: View {
    let title: String
    @Binding var url: URL?

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(url?.lastPathComponent ?? "None")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Button("Choose…") {
                let p = NSOpenPanel()
                p.allowedFileTypes = ["mp4", "mov", "m4v"]
                p.canChooseDirectories = false
                if p.runModal() == .OK { url = p.url }
            }
            Button("Clear") { url = nil }.disabled(url == nil)
        }
    }
}

struct WidgetEditor: View {
    @Binding var item: WidgetItem
    var onDelete: () -> Void
    @ObservedObject var fonts = FontLibrary.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.kind.title).bold()
                Spacer()
                Button("Remove", action: onDelete)
            }
            if item.kind == .text { TextField("Text", text: $item.text) }
            slider("X", $item.x, 0...1)
            slider("Y", $item.y, 0...1)
            slider("Size", $item.size, 20...400)
            slider("Opacity", $item.opacity, 0.1...1)
            ColorPicker("Color", selection: Binding(
                get: { Color(hex: item.colorHex) },
                set: { item.colorHex = $0.hex }))
            HStack {
                Picker("Font", selection: Binding(get: { item.fontName ?? "" },
                                                  set: { item.fontName = $0.isEmpty ? nil : $0 })) {
                    Text("System").tag("")
                    ForEach(fonts.allFamilies, id: \.self) { f in
                        Text(fonts.isImported(f) ? "★ \(f)" : f).tag(f)
                    }
                }
                Button("Import…") { fonts.pickAndImport() }
            }
            GlassControls(glass: $item.glass, defaultPadding: 22)
        }
    }

    private func slider(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        HStack { Text(label).frame(width: 60, alignment: .leading); Slider(value: v, in: r) }
    }
}
