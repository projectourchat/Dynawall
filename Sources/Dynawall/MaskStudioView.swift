// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct MaskStudioView: View {
    @ObservedObject var model: MaskModel
    @State private var exportName = "My cutout"
    @State private var exportFormat = "hevc"

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ZStack {
                    MaskCanvas(model: model)
                    if model.url == nil {
                        Text("Open a video to start masking")
                            .foregroundColor(.secondary)
                            .allowsHitTesting(false)
                    }
                }
                Divider()
                transport.padding(10)
            }
            Divider()
            ScrollView { panel.padding(14) }
                .frame(width: 310)
        }
        .frame(minWidth: 1020, minHeight: 660)
    }

    // MARK: transport

    private var transport: some View {
        HStack(spacing: 10) {
            Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
                .frame(width: 60)
            Button("◀︎") { model.step(-1) }
            Button("▶︎") { model.step(1) }
            Text(timeText).font(.system(.body, design: .monospaced)).frame(width: 130, alignment: .leading)
            Scrubber(model: model)
        }
    }

    private var timeText: String {
        String(format: "%.2f / %.2f s", model.currentTime, model.duration)
    }

    // MARK: side panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox(label: Text("Source").font(.headline)) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button("Open video…") { model.openVideoPanel() }
                        Button("Open project…") { model.openProjectPanel() }
                        Button("Save project…") { model.saveProjectPanel() }.disabled(model.url == nil)
                    }
                    Text(model.url?.lastPathComponent ?? "No video loaded").font(.caption).foregroundColor(.secondary)
                    if model.duration > 0 {
                        Text(String(format: "%.1f s · %.0f × %.0f · %.0f fps",
                                    model.duration, model.videoSize.width, model.videoSize.height, model.fps))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }.padding(6)
            }

            GroupBox(label: Text("Mask shapes").font(.headline)) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("", selection: $model.tool) {
                        Text("Draw").tag(MaskModel.Tool.draw)
                        Text("Edit").tag(MaskModel.Tool.edit)
                        Text("Hand").tag(MaskModel.Tool.hand)
                    }.pickerStyle(SegmentedPickerStyle())
                    Picker("", selection: $model.drawSubtract) {
                        Text("Keep (add)").tag(false)
                        Text("Cut out (subtract)").tag(true)
                    }.pickerStyle(SegmentedPickerStyle())
                    HStack {
                        Button("Undo") { model.undo() }
                        Button("Redo") { model.redo() }
                    }
                    HStack {
                        Button("Add keyframe") { model.addKeyHere() }.disabled(model.selectedID == nil)
                    }
                    HStack {
                        Button("Delete keyframe") { model.deleteKeyHere() }.disabled(model.selectedID == nil)
                        Button("Delete shape") { model.deleteSelected() }.disabled(model.selectedID == nil)
                        Button("Clear") { model.clearAll() }.disabled(model.shapes.isEmpty)
                    }
                    ForEach(model.shapes) { s in
                        HStack {
                            Circle().fill(s.subtract ? Color.red : Color.green).frame(width: 9, height: 9)
                            Text(s.name)
                            Spacer()
                            Text("\(s.keys.count) key\(s.keys.count == 1 ? "" : "s")")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        .padding(4)
                        .background(model.selectedID == s.id ? Color.accentColor.opacity(0.25) : Color.clear)
                        .cornerRadius(4)
                        .contentShape(Rectangle())
                        .onTapGesture { model.selectedID = s.id }
                    }
                    Text("Draw: click to place points. The shape stays open until you click its first point again (it lights up) - nothing joins automatically. Delete or ⌘Z removes the last point, Esc discards the shape.\nEdit: drag a point or a whole shape. Changing a shape at a different time makes a keyframe, and it morphs between keyframes. Double-click an edge to add a point, Shift-click a point to delete it.\nDrop a video or .vwmask file anywhere on the canvas to open it.\n\nShortcuts: ⌘Z / ⇧⌘Z undo / redo · ⌘C ⌘X ⌘V ⌘D copy / cut / paste / duplicate · Delete remove · Tab next shape · ⌥ + arrows nudge (⇧ = bigger) · ⌘O / ⇧⌘O / ⌘S open video / project / save · ⌘+ ⌘- ⌘0 zoom / fit · V edit, P draw, H hand · K keyframe · I / O trim in / out · Space play · ← → frame (⇧ = 10) · Home / End.\nZoom with pinch or ⌘-scroll, pan with two fingers or the Hand tool (or hold ⌥ while dragging).")
                        .font(.caption).foregroundColor(.secondary)
                }.padding(6)
            }

            GroupBox(label: Text("Auto subject").font(.headline)) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("", selection: $model.auto) {
                        Text("Off").tag("off")
                        Text("People").tag("person")
                        Text("Any subject").tag("subject")
                    }.pickerStyle(SegmentedPickerStyle())
                    Text(autoNote).font(.caption).foregroundColor(.secondary)
                }.padding(6)
            }

            GroupBox(label: Text("Refine edge").font(.headline)) {
                VStack(alignment: .leading, spacing: 6) {
                    sliderRow("Feather", $model.feather, 0...30)
                    sliderRow("Expand", $model.expand, -20...20)
                    Toggle("Invert mask", isOn: $model.invert)
                }.padding(6)
            }

            GroupBox(label: Text("View").font(.headline)) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Zoom").frame(width: 60, alignment: .leading)
                        Slider(value: Binding(get: { Double(model.viewZoom) }, set: { model.viewZoom = CGFloat($0) }), in: 0.2...10)
                        Button("Fit") { model.viewZoom = 1; model.viewPan = .zero }
                    }
                    Picker("Background", selection: $model.previewBG) {
                        Text("Checker").tag("checker")
                        Text("Black").tag("black")
                        Text("White").tag("white")
                        Text("Green").tag("green")
                        Text("Pink").tag("magenta")
                    }
                    Toggle("Show matte (black / white)", isOn: $model.matte)
                }.padding(6)
            }

            GroupBox(label: Text("Trim").font(.headline)) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(format: "In %.2f s   Out %.2f s", model.trimIn, model.trimOut)).font(.caption)
                    HStack {
                        Button("Set In here") { model.trimIn = min(model.currentTime, model.trimOut - 0.1) }
                        Button("Set Out here") { model.trimOut = max(model.currentTime, model.trimIn + 0.1) }
                        Button("Reset") { model.trimIn = 0; model.trimOut = model.duration }
                    }
                }.padding(6)
            }

            GroupBox(label: Text("Export").font(.headline)) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("File name", text: $exportName)
                    Picker("Format", selection: $exportFormat) {
                        Text("HEVC with alpha (small)").tag("hevc")
                        Text("ProRes 4444 (large, most compatible)").tag("prores")
                    }
                    HStack {
                        Button("Export & use as foreground") {
                            model.export(name: exportName, prores: exportFormat == "prores")
                        }.disabled(model.url == nil || model.exporting)
                        if model.exporting { Button("Cancel") { model.cancelExport() } }
                    }
                    if model.exporting || model.progress > 0 {
                        ProgressView(value: model.progress)
                    }
                    if let u = model.lastExport {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                    }
                    if !model.status.isEmpty {
                        Text(model.status).font(.caption).foregroundColor(.secondary)
                    }
                }.padding(6)
            }
        }
    }

    private var autoNote: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.majorVersion >= 14 { return "People works on macOS 12+, Any subject on macOS 14+. Shapes below are added to the result (Keep) or removed from it (Cut out)." }
        if v.majorVersion >= 12 { return "People is available on this Mac. Any subject needs macOS 14 or newer. Use shapes for everything else." }
        return "Auto cut-out needs macOS 12 or newer. Use the shape tools instead."
    }

    private func sliderRow(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).frame(width: 60, alignment: .leading)
            Slider(value: value, in: range)
            Text(String(format: "%.1f", value.wrappedValue)).frame(width: 36)
        }
    }
}

/// Timeline slider with markers for the selected shape's keyframes (yellow) and the trim range (blue).
struct Scrubber: View {
    @ObservedObject var model: MaskModel

    private var keyTimes: [Double] {
        guard let id = model.selectedID, let s = model.shapes.first(where: { $0.id == id }) else { return [] }
        return s.keys.map { $0.t }
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Slider(value: Binding(get: { model.currentTime }, set: { model.seek($0) }),
                       in: 0...max(0.01, model.duration))
                    .padding(.top, 8)
                ForEach(Array(keyTimes.enumerated()), id: \.offset) { item in
                    Rectangle().fill(Color.yellow).frame(width: 2, height: 8)
                        .offset(x: x(item.element, g.size.width), y: 0)
                }
                Rectangle().fill(Color.blue).frame(width: 2, height: 8).offset(x: x(model.trimIn, g.size.width), y: 24)
                Rectangle().fill(Color.blue).frame(width: 2, height: 8).offset(x: x(model.trimOut, g.size.width), y: 24)
            }
        }
        .frame(height: 34)
    }

    private func x(_ t: Double, _ w: CGFloat) -> CGFloat {
        let d = max(0.01, model.duration)
        return 7 + CGFloat(t / d) * (w - 14)
    }
}

final class MaskStudioController {
    static let shared = MaskStudioController()
    private var window: NSWindow?
    let model = MaskModel()

    func show(video: URL? = nil) {
        if window == nil {
            model.onFinished = { url in
                // the new cutout becomes a foreground layer; when all five are used it replaces the top one
                let s = SettingsStore.shared
                let layer = ForegroundLayer(path: url.path)
                if s.fronts.count < SettingsStore.maxFronts { s.fronts.append(layer) }
                else { s.fronts[s.fronts.count - 1] = layer }
            }
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 740),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "Mask Studio"
            w.contentView = NSHostingView(rootView: MaskStudioView(model: model))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let v = video { model.load(v) }
    }
}
