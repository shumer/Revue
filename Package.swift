// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Revue",
    platforms: [.macOS("27.0"), .iOS("18.0")],
    products: [
        .executable(name: "Revue", targets: ["Revue"]),
        // The iPhone app (shumer/Revue-ios) is built on these three.
        .library(name: "GitHubAPI", targets: ["GitHubAPI"]),
        .library(name: "RevueCore", targets: ["RevueCore"]),
        .library(name: "CodeHighlight", targets: ["CodeHighlight"])
    ],
    dependencies: [
        .package(url: "https://github.com/raspu/Highlightr", exact: "2.3.0"),
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", exact: "2.4.1")
    ],
    targets: [
        .target(name: "GitHubAPI"),
        .target(name: "RevueCore", dependencies: ["GitHubAPI"]),
        // Highlightr behind color runs, so that the Mac and the iPhone color code the same way.
        .target(name: "CodeHighlight", dependencies: ["RevueCore", .product(name: "Highlightr", package: "Highlightr")]),
        .executableTarget(name: "Revue", dependencies: ["GitHubAPI", "RevueCore", "CodeHighlight",
                                                  .product(name: "MarkdownUI", package: "swift-markdown-ui")]),
        .target(name: "TestSupport", dependencies: ["GitHubAPI"], path: "Tests/TestSupport"),
        .testTarget(name: "GitHubAPITests", dependencies: ["GitHubAPI", "TestSupport"]),
        .testTarget(name: "RevueCoreTests", dependencies: ["RevueCore", "GitHubAPI", "TestSupport"])
    ]
)
