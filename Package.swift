// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PadDeck",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CMultitouch"),
        .target(name: "PadDeckCore"),
        .executableTarget(name: "PadDeck", dependencies: ["CMultitouch", "PadDeckCore"]),
        .testTarget(name: "PadDeckCoreTests", dependencies: ["PadDeckCore"]),
    ],
    swiftLanguageModes: [.v5]
)
