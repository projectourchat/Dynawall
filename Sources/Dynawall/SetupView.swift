// Dynawall · by Neoblizz7x
import SwiftUI

/// Shown when Dynawall opens, and again every time it opens, until every feature is on. "Enable later" skips it for now.
struct SetupView: View {
    @ObservedObject var manager = SetupManager.shared
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(manager.pending == 0 ? "Everything is enabled" : "Set up Dynawall")
                    .font(.title2).bold()
                Text(manager.pending == 0
                     ? "All features and permissions are on. You can change them any time in Settings."
                     : "Turn everything on to get the most out of Dynawall. macOS will ask for the permissions it needs. If you skip, this window comes back the next time Dynawall opens, until everything is on.")
                    .font(.callout).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    section("System", system: true)
                    section("App features", system: false)
                }
            }

            HStack {
                Text(manager.pending == 0 ? "" : "\(manager.pending) still off")
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("Enable later") { close() }
                Button(manager.pending == 0 ? "Done" : "Enable all") {
                    if manager.pending == 0 { close() } else { manager.enableAll() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(manager.busy)
            }
        }
        .padding(20)
        .frame(width: 580, height: 600)
        .onAppear { manager.refresh() }
    }

    private func section(_ title: String, system: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ForEach(manager.features.filter { $0.system == system }) { f in
                row(f)
            }
        }
    }

    private func row(_ f: SetupFeature) -> some View {
        let note: String? = {
            switch f.state {
            case .needsPermission(let m), .standby(let m), .unavailable(let m): return m
            default: return nil
            }
        }()
        return GroupBox {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: f.icon).font(.title3).frame(width: 26).foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(f.title).bold()
                    Text(f.detail).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let n = note {
                        Text(n).font(.caption).foregroundColor(color(f.state)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(badge(f.state)).font(.caption).bold().foregroundColor(color(f.state))
                    switch f.state {
                    case .off:
                        Button("Enable") { manager.enable(f.id) }
                    case .needsPermission:
                        Button("Allow…") { manager.enable(f.id) }
                    default:
                        EmptyView()
                    }
                }
            }.padding(4)
        }
    }

    private func badge(_ s: FeatureState) -> String {
        switch s {
        case .on: return "On"
        case .off: return "Off"
        case .needsPermission: return "Needs permission"
        case .standby: return "Ready"
        case .unavailable: return "Unavailable"
        }
    }

    private func color(_ s: FeatureState) -> Color {
        switch s {
        case .on: return .green
        case .off, .unavailable: return .secondary
        case .needsPermission: return .orange
        case .standby: return .blue
        }
    }
}
