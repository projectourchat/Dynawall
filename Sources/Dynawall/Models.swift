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

final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @Published var backVideoURL: URL? { didSet { save() } }
    @Published var frontVideoURL: URL? { didSet { save() } }
    @Published var widgets: [WidgetItem] { didSet { save() } }
    @Published var mods: [ModInstance] { didSet { save() } }
    @Published var audioMode: String { didSet { save() } }
    @Published var audioApp: String { didSet { save() } }
    @Published var frontKey: String { didSet { save() } }
    @Published var keyAmount: Double { didSet { save() } }
    @Published var perf: PerfSettings { didSet { save() } }

    private struct Persisted: Codable {
        var back: String?
        var front: String?
        var widgets: [WidgetItem]
        var mods: [ModInstance]?
        var audioMode: String?
        var audioApp: String?
        var frontKey: String?
        var keyAmount: Double?
        var perf: PerfSettings?
    }
    private let key = "settings.v1"

    private init() {
        var b: URL?, f: URL?, w: [WidgetItem] = [WidgetItem(kind: .clock)], m: [ModInstance] = [], am = "off", aa = "", fk = "none", ka = 0.5, pf = PerfSettings()
        if let d = UserDefaults.standard.data(forKey: key),
           let p = try? JSONDecoder().decode(Persisted.self, from: d) {
            b = p.back.map { URL(fileURLWithPath: $0) }
            f = p.front.map { URL(fileURLWithPath: $0) }
            w = p.widgets
            m = p.mods ?? []
            am = p.audioMode ?? "off"
            aa = p.audioApp ?? ""
            fk = p.frontKey ?? "none"
            ka = p.keyAmount ?? 0.5
            pf = p.perf ?? PerfSettings()
        }
        backVideoURL = b
        frontVideoURL = f
        widgets = w
        mods = m
        audioMode = am
        audioApp = aa
        frontKey = fk
        keyAmount = ka
        perf = pf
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
        let p = Persisted(back: backVideoURL?.path, front: frontVideoURL?.path, widgets: widgets, mods: mods, audioMode: audioMode, audioApp: audioApp, frontKey: frontKey, keyAmount: keyAmount, perf: perf)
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
