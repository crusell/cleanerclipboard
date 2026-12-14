// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CleanerClipboard",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        // Pure decisions, Foundation only: tested without AppKit.
        .target(name: "ClipCore"),
        .executableTarget(
            name: "CleanerClipboard",
            dependencies: ["ClipCore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "ClipCoreTests", dependencies: ["ClipCore"]),
    ]
)
