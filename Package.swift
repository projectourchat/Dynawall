// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Dynawall",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Dynawall",
            path: "Sources/Dynawall"
        )
    ]
)
