// Dynawall · by Neoblizz7x
// Universal X / Y / Z rotation for every widget and mod (native SwiftUI, no web view needed).

import SwiftUI

/// Rotates a widget or mod around its own centre.
///  - X tilt: top edge away from you when positive
///  - Y turn: around the vertical axis
///  - Z spin: in the plane of the screen, clockwise when positive
///  - Depth: perspective distance in px; smaller = stronger 3D
extension View {
    @ViewBuilder func dyRotated(_ r: ModRotation?) -> some View {
        if let r = r, r.isActive {
            // SwiftUI's perspective is relative (about 0 = flat … 1 = strong); map the px depth onto it
            let persp = CGFloat(min(1.5, max(0.05, 600 / max(100, r.perspective))))
            self
                .rotation3DEffect(.degrees(r.x), axis: (x: 1, y: 0, z: 0), anchor: .center, anchorZ: 0, perspective: persp)
                .rotation3DEffect(.degrees(r.y), axis: (x: 0, y: 1, z: 0), anchor: .center, anchorZ: 0, perspective: persp)
                .rotationEffect(.degrees(r.z), anchor: .center)
        } else {
            self
        }
    }
}

/// Settings controls for a rotation. `base` is a default that came with a mod's manifest (the first edit starts from it).
struct RotationControls: View {
    @Binding var rot: ModRotation?
    var base: ModRotation? = nil
    @State private var open = false

    private var current: ModRotation { rot ?? base ?? ModRotation() }

    private func bind(_ kp: WritableKeyPath<ModRotation, Double>) -> Binding<Double> {
        Binding(get: { current[keyPath: kp] },
                set: { v in
                    var r = current
                    r[keyPath: kp] = v
                    rot = r
                })
    }

    var body: some View {
        DisclosureGroup("Rotation", isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                row("X tilt", bind(\.x), -180...180)
                row("Y turn", bind(\.y), -180...180)
                row("Z spin", bind(\.z), -180...180)
                row("Depth", bind(\.perspective), 200...3000, unit: "")
                HStack {
                    Text("Degrees around the centre. Depth: smaller = stronger 3D.")
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Reset") { rot = nil }.disabled(rot == nil)
                }
            }.padding(.top, 4)
        }
    }

    private func row(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, unit: String = "°") -> some View {
        HStack {
            Text(label).frame(width: 60, alignment: .leading)
            Slider(value: v, in: r)
            Text(String(format: "%.0f", v.wrappedValue) + unit).frame(width: 48, alignment: .trailing).foregroundColor(.secondary)
        }
    }
}
