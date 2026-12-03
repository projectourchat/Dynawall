// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "VideoWallpaper",
    platforms: [.macOS(.v11)],
    targets: [
        .executableTarget(name: "VideoWallpaper", path: "Sources/VideoWallpaper")
    ]
)
