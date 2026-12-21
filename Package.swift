// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CopyText",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "TextCore"),
        .executableTarget(name: "CopyText", dependencies: ["TextCore"]),
        // XCTest needs full Xcode; this small runner checks the line-joining rules with plain asserts.
        .executableTarget(name: "TextCoreCheck", dependencies: ["TextCore"]),
    ]
)
