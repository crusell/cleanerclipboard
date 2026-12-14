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
        // The sealed history on disk: system SQLite, CryptoKit, Security and ImageIO.
        .target(name: "ClipStore", dependencies: ["ClipCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(
            name: "CleanerClipboard",
            dependencies: ["ClipCore", "ClipStore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // A window that copies on request, for the benchmarks. Not part of the app bundle.
        .executableTarget(name: "ClipFixture", swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "ClipCoreTests", dependencies: ["ClipCore"]),
        .testTarget(name: "ClipStoreTests", dependencies: ["ClipStore", "ClipCore"]),
        // Settings as saved in UserDefaults, in a throwaway domain.
        .testTarget(name: "CleanerClipboardTests", dependencies: ["CleanerClipboard", "ClipCore"]),
    ]
)
