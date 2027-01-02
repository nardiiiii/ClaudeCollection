// swift-tools-version:6.2
import PackageDescription

let swift5: SwiftSetting = .swiftLanguageMode(.v5)

// The logic shared with the Windows app, without views. Built instead of the app outside the Mac, or on it with COLLECTION_ENGINE=1.
#if os(macOS)
let buildsEngine = Context.environment["COLLECTION_ENGINE"] != nil
#else
let buildsEngine = true
#endif

// Only one Package may be created: the last one wins, whatever is assigned below.
func engine() -> Package { Package(
    name: "ClaudeCollection",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CPlatform", path: "EngineMain/CPlatform"),
        .target(
            name: "ClaudeCollection",
            dependencies: ["CPlatform"],
            path: "Sources",
            exclude: ["Platform/Look.swift"], // names of SwiftUI, AppKit and UIKit
            sources: ["Engine", "Platform", "Projects"]
                + ["ChatManager", "ClaudeLocator", "ClaudeProcess", "ClaudeProtocol", "ClawdDoing", "CodeTokens", "FileDiff", "LiveChat", "MessageAttachments",
                   "PromptHistory", "ShellOutput", "SlashSearch", "ToolDescription", "ToolDetails", "TranscriptReader"].map { "Chat/\($0).swift" }
                + ["Forecast", "LimitRow", "LimitStore", "LimitsText", "WeekLines"].map { "Limits/\($0).swift" }
                + ["GitActionModels", "GitActions", "GitCommand", "GitGraph", "GitMenu", "GitParser", "GitSite", "GitStore"].map { "Git/\($0).swift" },
            swiftSettings: [swift5, .define("ENGINE")]),
        .executableTarget(name: "collection-engine", dependencies: ["ClaudeCollection"], path: "EngineMain/Main", swiftSettings: [swift5]),
        .testTarget(
            name: "ClaudeCollectionTests",
            dependencies: ["ClaudeCollection"],
            path: "Tests",
            sources: ["Support", "ChatManagerTests", "ClaudeLocatorTests", "ClaudeProtocolTests", "ClawdDoingTests", "EngineTests", "FileDiffTests", "ForecastTests",
                      "GitActionsTests", "GitCommandTests", "GitGraphTests", "GitParserTests", "GitStoreTests", "LimitStoreTests", "LiveChatTests", "SessionScannerTests", "TranscriptReaderTests"].map { "\($0).swift" },
            resources: [.copy("Fixtures")],
            swiftSettings: [swift5, .define("ENGINE")]),
    ]
) }

func app() -> Package { Package(
    name: "ClaudeCollection",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6"),
    ],
    targets: [
        .executableTarget(
            name: "ClaudeCollection",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Sources",
            // The rest of the folder is only for Windows; the others also serve the phone.
            exclude: ["Engine", "EngineMain", "FileRequests", "Observation"].map { "Engine/\($0).swift" },
            swiftSettings: [swift5]),
        .testTarget(
            name: "ClaudeCollectionTests",
            dependencies: ["ClaudeCollection"],
            path: "Tests",
            exclude: ["EngineTests.swift"],
            resources: [.copy("Fixtures")],
            swiftSettings: [swift5]),
    ]
) }

let package = buildsEngine ? engine() : app()
