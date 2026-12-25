// swift-tools-version:6.2
import PackageDescription

let package = Package(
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
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "ClaudeCollectionTests",
            dependencies: ["ClaudeCollection"],
            path: "Tests",
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
