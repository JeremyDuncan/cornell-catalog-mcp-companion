// swift-tools-version: 6.0
import PackageDescription

let settings: [SwiftSetting] = [.swiftLanguageMode(.v5), .enableUpcomingFeature("BareSlashRegexLiterals")]

let package = Package(
    name: "CornellCatalogMCPCompanion",
    platforms: [.macOS(.v14)],
    targets: [
        // Everything that isn't UI: running the AI agents, the MCP check, Markdown, exports, history
        .target(name: "CatalogCore", swiftSettings: settings),
        .executableTarget(name: "CatalogApp", dependencies: ["CatalogCore"], swiftSettings: settings),
        .testTarget(name: "CatalogCoreTests", dependencies: ["CatalogCore"], swiftSettings: settings),
    ]
)
