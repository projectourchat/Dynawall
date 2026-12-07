// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case clock, date, text
    var id: String { rawValue }
    var title: String {
        switch self {
        case .clock: return "Clock"
        case .date: return "Date"
        case .text: return "Text"
        }
    }
}

struct WidgetItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: WidgetKind
    var text: String = "Hello"
    var x: Double = 0.5
    var y: Double = 0.4
    var size: Double = 140
    var opacity: Double = 1
    var colorHex: String = "#FFFFFF"
    var fontName: String? = nil
    var glass: GlassConfig? = nil
    var rot: ModRotation? = nil     // X / Y / Z rotation
}

/// One foreground video layer: a cutout with a real alpha channel (made in Mask Studio), drawn above the mods
/// "behind subject". The alpha is read from the file and blended by the window server; Dynawall keys nothing.
struct ForegroundLayer: Codable, Identifiable, Equatable {
    var id = UUID()
    var path: String
    var enabled = true
    var opacity = 1.0
    var fit = false              // false = fill the screen (crop), true = fit inside it

    var url: URL? { path.isEmpty ? nil : URL(fileURLWithPath: path) }
    var name: String { (path as NSString).lastPathComponent }
}

final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    /// Foreground layers are stacked in list order (the first is the lowest).
    static let maxFronts = 5

    @Published var backVideoURL: URL? { didSet { save() } }
    @Published var fronts: [ForegroundLayer] { didSet { save() } }
    @Published var widgets: [WidgetItem] { didSet { save() } }
    @Published var mods: [ModInstance] { didSet { save() } }
    @Published var audioMode: String { didSet { save() } }
    @Published var audioApp: String { didSet { save() } }
    @Published var perf: PerfSettings { didSet { save() } }
    /// Global glass renderer settings (system vs Liquid Engine, quality, feature toggles).
    @Published var glass: GlassSettings { didSet { save() } }

    private struct Persisted: Codable {
        var back: String?
        var front: String?
        var widgets: [WidgetItem]
        var mods: [ModInstance]?
        var audioMode: String?
        var audioApp: String?
        var frontKey: String?       // old colour keying: read only to migrate
        var keyAmount: Double?
        var perf: PerfSettings?
        var fronts: [ForegroundLayer]?
        var glass: GlassSettings?
    }
    private let key = "settings.v1"

    private init() {
        var b: URL?, fr: [ForegroundLayer] = [], w: [WidgetItem] = [WidgetItem(kind: .clock)], m: [ModInstance] = [], am = "off", aa = "", pf = PerfSettings(), gl = GlassSettings()
        if let d = UserDefaults.standard.data(forKey: key),
           let p = try? JSONDecoder().decode(Persisted.self, from: d) {
            b = p.back.map { URL(fileURLWithPath: $0) }
            if let list = p.fronts {
                fr = list
            } else if let f = p.front {
                // one foreground from an older version. Colour keying is gone, so a keyed one would now cover the
                // screen with a solid picture: keep it in the list but switched off.
                var layer = ForegroundLayer(path: f)
                layer.enabled = (p.frontKey ?? "none") == "none"
                fr = [layer]
            }
            w = p.widgets
            m = p.mods ?? []
            am = p.audioMode ?? "off"
            aa = p.audioApp ?? ""
            pf = p.perf ?? PerfSettings()
            gl = p.glass ?? GlassSettings()
        }
        backVideoURL = b
        fronts = Array(fr.prefix(SettingsStore.maxFronts))
        widgets = w
        mods = m
        audioMode = am
        audioApp = aa
        perf = pf
        glass = gl
    }

    private var saveWork: DispatchWorkItem?

    /// Slider drags change settings dozens of times a second; write them once things settle.
    private func save() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        let p = Persisted(back: backVideoURL?.path, front: nil, widgets: widgets, mods: mods, audioMode: audioMode, audioApp: audioApp, frontKey: nil, keyAmount: nil, perf: perf, fronts: fronts, glass: glass)
        if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: key) }
    }
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(.sRGB,
                  red: Double((v >> 16) & 255) / 255,
                  green: Double((v >> 8) & 255) / 255,
                  blue: Double(v & 255) / 255,
                  opacity: 1)
    }
    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return String(format: "#%02X%02X%02X",
                      Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}
