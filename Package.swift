// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Revue",
    platforms: [.macOS("27.0")],
    products: [.executable(name: "Revue", targets: ["Revue"])],
    targets: [
        .target(name: "GitHubAPI"),
        .target(name: "RevueCore", dependencies: ["GitHubAPI"]),
        .executableTarget(name: "Revue", dependencies: ["GitHubAPI", "RevueCore"]),
        .testTarget(name: "GitHubAPITests", dependencies: ["GitHubAPI"]),
        .testTarget(name: "RevueCoreTests", dependencies: ["RevueCore", "GitHubAPI"])
    ]
)
