// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "Dynawall",
    platforms: [.macOS(.v11)],
    targets: [
        .executableTarget(name: "Dynawall", path: "Sources/Dynawall")
    ]
)
