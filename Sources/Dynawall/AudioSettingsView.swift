// Dynawall · by Neoblizz7x
import SwiftUI
import AppKit

struct AudioSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var audio = AudioController.shared
    @ObservedObject var analyzer = AudioAnalyzer.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox(label: Text("Audio source for reactive mods").font(.headline)) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Source", selection: $store.audioMode) {
                            Text("Off").tag("off")
                            Text("All system audio").tag("system")
                            Text("One app only").tag("app")
                            Text("Input device (mic / BlackHole)").tag("input")
                        }
                        .pickerStyle(RadioGroupPickerStyle())

                        if store.audioMode == "app" {
                            HStack {
                                Picker("App", selection: $store.audioApp) {
                                    ForEach(audio.apps) { Text($0.name).tag($0.id) }
                                }
                                Button("Refresh") { audio.refreshApps() }
                            }
                        }

                        Text(audio.status).font(.caption).foregroundColor(.secondary)

                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.gray.opacity(0.25))
                                Rectangle().fill(Color.green)
                                    .frame(width: g.size.width * CGFloat(min(1, max(0, analyzer.level))))
                            }
                        }
                        .frame(height: 8)
                        .cornerRadius(4)

                        HStack {
                            Button("Open Screen Recording settings") { open("Privacy_ScreenCapture") }
                            Button("Open Microphone settings") { open("Privacy_Microphone") }
                        }
                    }.padding(6)
                }

                Text("All system audio and One app only use ScreenCaptureKit: they need macOS 13 or newer and the Screen Recording permission (nothing is recorded or saved). On older macOS, route audio through a virtual device such as BlackHole and choose Input device.")
                    .font(.caption).foregroundColor(.secondary)
            }.padding(20)
        }
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
