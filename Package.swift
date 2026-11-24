// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PressCockpitEditor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "PressCockpitEditor"),
        .testTarget(name: "PressCockpitEditorTests", dependencies: ["PressCockpitEditor"])
    ]
)
