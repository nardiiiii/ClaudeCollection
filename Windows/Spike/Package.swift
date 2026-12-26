// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Spike",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CPlatform", path: "CPlatform"),
        .target(name: "ClaudeCollection", dependencies: ["CPlatform"], path: ".",
                sources: ["Sources/ClaudeCollection", "Support"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "spike", dependencies: ["ClaudeCollection"], path: "Sources/spike",
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ClaudeCollectionTests", dependencies: ["ClaudeCollection"], path: "Tests",
                    resources: [.copy("Fixtures")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SpikeTests", dependencies: ["ClaudeCollection"], path: "SpikeTests",
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
