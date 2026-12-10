// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Revue",
    platforms: [.macOS("27.0")],
    products: [.executable(name: "Revue", targets: ["Revue"])],
    dependencies: [
        .package(url: "https://github.com/raspu/Highlightr", exact: "2.3.0"),
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", exact: "2.4.1")
    ],
    targets: [
        .target(name: "GitHubAPI"),
        .target(name: "RevueCore", dependencies: ["GitHubAPI"]),
        .executableTarget(name: "Revue", dependencies: ["GitHubAPI", "RevueCore", .product(name: "Highlightr", package: "Highlightr"),
                                                  .product(name: "MarkdownUI", package: "swift-markdown-ui")]),
        .target(name: "TestSupport", dependencies: ["GitHubAPI"], path: "Tests/TestSupport"),
        .testTarget(name: "GitHubAPITests", dependencies: ["GitHubAPI", "TestSupport"]),
        .testTarget(name: "RevueCoreTests", dependencies: ["RevueCore", "GitHubAPI", "TestSupport"])
    ]
)
