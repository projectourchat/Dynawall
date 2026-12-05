// Dynawall · by Neoblizz7x
import AppKit
import Combine
import AVFoundation

struct RunningApp: Identifiable, Hashable {
    let id: String      // bundle identifier
    let name: String
}

final class AudioController: ObservableObject {
    static let shared = AudioController()
    @Published var status = "Off"
    @Published var apps: [RunningApp] = []

    private var bag = Set<AnyCancellable>()
    private var sc: AnyObject?
    private var input: InputCapture?
    private var generation = 0

    private init() { refreshApps() }

    func start(store: SettingsStore) {
        Publishers.CombineLatest(store.$audioMode, store.$audioApp)
            .removeDuplicates(by: { $0.0 == $1.0 && $0.1 == $1.1 })
            .sink { [weak self] mode, app in self?.apply(mode: mode, app: app) }
            .store(in: &bag)
    }

    func refreshApps() {
        let me = Bundle.main.bundleIdentifier
        apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != me }
            .map { RunningApp(id: $0.bundleIdentifier!, name: $0.localizedName ?? $0.bundleIdentifier!) }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private func apply(mode: String, app: String) {
        generation += 1
        let gen = generation
        stopAll()
        switch mode {
        case "system":
            startSC(bundleID: nil, name: "all system audio", gen: gen)
        case "app":
            if app.isEmpty { status = "Choose an app"; return }
            startSC(bundleID: app, name: apps.first(where: { $0.id == app })?.name ?? app, gen: gen)
        case "input":
            startInput(gen: gen)
        default:
            status = "Off"
        }
    }

    private func stopAll() {
        if #available(macOS 13.0, *), let c = sc as? SCAudioCapture { c.stop() }
        sc = nil
        input?.stop()
        input = nil
        AudioAnalyzer.shared.stop()
    }

    private func startSC(bundleID: String?, name: String, gen: Int) {
        guard #available(macOS 13.0, *) else {
            status = "System / per-app capture needs macOS 13 or newer. Use \"Input device\" with BlackHole instead."
            return
        }
        AudioAnalyzer.shared.start()
        let cap = SCAudioCapture()
        cap.onSamples = { s, r in AudioAnalyzer.shared.push(s, rate: r) }
        cap.onStop = { [weak self] err in
            DispatchQueue.main.async {
                if let err = err, self?.generation == gen { self?.status = "Capture stopped: \(err.localizedDescription)" }
            }
        }
        sc = cap
        status = "Starting…"
        Task {
            var failure: String? = nil
            do {
                try await cap.start(bundleID: bundleID)
            } catch {
                failure = "Could not start: \(error.localizedDescription). Allow Screen Recording for Dynawall in System Settings > Privacy & Security, then pick the source again."
            }
            let message = failure ?? "Capturing \(name)"
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.generation == gen else { return }
                self.status = message
            }
        }
    }

    private func startInput(gen: Int) {
        status = "Starting…"
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self = self, self.generation == gen else { return }
                guard ok else { self.status = "Microphone access was denied (System Settings > Privacy & Security > Microphone)."; return }
                AudioAnalyzer.shared.start()
                let cap = InputCapture()
                cap.onSamples = { s, r in AudioAnalyzer.shared.push(s, rate: r) }
                do {
                    try cap.start()
                    self.input = cap
                    self.status = "Listening to the default input device"
                } catch {
                    self.status = "Input failed: \(error.localizedDescription)"
                }
            }
        }
    }
}
