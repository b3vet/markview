// swift-tools-version: 6.0
import PackageDescription

// The app is built with SwiftPM; the Quick Look extension (Sources/MarkViewQL)
// is compiled by scripts/build.sh because app extensions need a custom entry point.
let package = Package(
    name: "MarkView",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "MarkView",
            path: "Sources",
            exclude: ["MarkViewQL"],
            sources: ["MarkView", "Shared"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
