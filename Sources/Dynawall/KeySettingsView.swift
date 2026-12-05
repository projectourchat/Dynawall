// Dynawall · by Neoblizz7x
import SwiftUI

struct ForegroundKeyControls: View {
    @ObservedObject var store: SettingsStore
    @State private var alpha: Bool? = nil
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(statusText).font(.caption).foregroundColor(statusColor)

            Picker("Transparency", selection: $store.frontKey) {
                Text("File's alpha").tag("none")
                Text("Remove black").tag("black")
                Text("Remove green").tag("green")
                Text("Remove blue").tag("blue")
            }
            .pickerStyle(SegmentedPickerStyle())

            if store.frontKey != "none" {
                HStack {
                    Text("Amount").frame(width: 60, alignment: .leading)
                    Slider(value: $store.keyAmount, in: 0...1)
                }
            }
            Button("Create a cutout in Mask Studio…") { MaskStudioController.shared.show() }
            Text("Real transparency needs HEVC with alpha or ProRes 4444 (.mov). A normal MP4 (H.264) has no alpha. For those, pick Remove black / green / blue to key out the background colour.")
                .font(.caption).foregroundColor(.secondary)
        }
        .onAppear { check(store.frontVideoURL) }
        .onReceive(store.$frontVideoURL) { check($0) }
    }

    private var statusText: String {
        if store.frontVideoURL == nil { return "No foreground video chosen." }
        if checking { return "Checking the file…" }
        switch alpha {
        case .some(true): return "✓ This file has an alpha channel, so its transparency is used."
        case .some(false): return "⚠︎ No alpha channel found in this file, which is why it shows black. Use a key option below, or re-export it as HEVC with alpha / ProRes 4444."
        case .none: return "Could not read this file's video track."
        }
    }

    private var statusColor: Color {
        if alpha == true { return .green }
        if alpha == false { return .orange }
        return .secondary
    }

    private func check(_ url: URL?) {
        guard let url = url else { alpha = nil; checking = false; return }
        checking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = VideoKey.hasAlpha(url)
            DispatchQueue.main.async { alpha = r; checking = false }
        }
    }
}
