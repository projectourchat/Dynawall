// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

/// The foreground section of Settings > Layers: up to five cutout videos stacked above the mods "behind subject".
/// Each one is a file with a real alpha matte (made in Mask Studio); Dynawall reads that alpha, nothing is keyed.
struct ForegroundLayersControls: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Foreground layers (\(store.fronts.count)/\(SettingsStore.maxFronts))").font(.subheadline).bold()
                Spacer()
                Button("Add layer…", action: add).disabled(store.fronts.count >= SettingsStore.maxFronts)
            }
            if store.fronts.isEmpty {
                Text("None yet. Add a cutout video, or make one in Mask Studio.")
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach($store.fronts) { $layer in
                ForegroundRow(layer: $layer,
                              position: (store.fronts.firstIndex { $0.id == layer.id } ?? 0) + 1,
                              count: store.fronts.count,
                              onMove: { move(layer.id, by: $0) },
                              onRemove: { store.fronts.removeAll { $0.id == layer.id } })
                Divider()
            }
            Button("Create a cutout in Mask Studio…") { MaskStudioController.shared.show() }
            Text("Layer 1 is the lowest. Each cutout is a video with an alpha channel (HEVC with alpha, or ProRes 4444 .mov), which is what Mask Studio exports. Dynawall reads that alpha matte and plays the file as an overlay: no colour keying and no filter runs on the frames, so the window server does the blending on the GPU. ProRes 4444 is converted to HEVC with alpha once, when it is added.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add() {
        guard store.fronts.count < SettingsStore.maxFronts else { return }
        let p = NSOpenPanel()
        p.allowedFileTypes = ["mov", "mp4", "m4v"]
        p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url { store.fronts.append(ForegroundLayer(path: u.path)) }
    }

    private func move(_ id: UUID, by d: Int) {
        guard let i = store.fronts.firstIndex(where: { $0.id == id }) else { return }
        let j = i + d
        guard j >= 0, j < store.fronts.count else { return }
        store.fronts.swapAt(i, j)
    }
}

private struct ForegroundRow: View {
    @Binding var layer: ForegroundLayer
    let position: Int
    let count: Int
    var onMove: (Int) -> Void
    var onRemove: () -> Void
    @State private var alpha: Bool? = nil
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("", isOn: $layer.enabled).labelsHidden()
                VStack(alignment: .leading) {
                    Text("Layer \(position)").bold()
                    Text(layer.name).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer()
                Button { onMove(-1) } label: { Image(systemName: "arrow.down") }
                    .help("Lower").disabled(position <= 1)
                Button { onMove(1) } label: { Image(systemName: "arrow.up") }
                    .help("Raise").disabled(position >= count)
                Button("Replace…", action: choose)
                Button("Remove", action: onRemove)
            }
            Text(status).font(.caption).foregroundColor(statusColor).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Opacity").frame(width: 60, alignment: .leading)
                Slider(value: $layer.opacity, in: 0...1)
                Toggle("Fit", isOn: $layer.fit).help("Fit the whole picture inside the screen instead of filling it")
            }
        }
        .onAppear { check(layer.url) }
        .onChange(of: layer.path) { _, _ in check(layer.url) }
    }

    private var status: String {
        if checking { return "Checking the file…" }
        switch alpha {
        case .some(true): return "✓ Alpha matte found: the transparency is read from the file."
        case .some(false): return "⚠︎ No alpha channel in this file, so it plays as a solid picture. Make a cutout in Mask Studio."
        case .none: return "Could not read this file's video track."
        }
    }

    private var statusColor: Color {
        if alpha == true { return .green }
        if alpha == false { return .orange }
        return .secondary
    }

    private func choose() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ["mov", "mp4", "m4v"]
        p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url { layer.path = u.path }
    }

    private func check(_ url: URL?) {
        guard let url = url else { alpha = nil; checking = false; return }
        checking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = VideoAlpha.hasAlpha(url)
            DispatchQueue.main.async { alpha = r; checking = false }
        }
    }
}
