import Foundation

/// One file attached to a release.
public struct ReleaseAsset: Decodable, Equatable, Sendable {
    public let name: String
    public let browserDownloadUrl: URL
    public let size: Int

    public init(name: String, browserDownloadUrl: URL, size: Int) {
        self.name = name
        self.browserDownloadUrl = browserDownloadUrl
        self.size = size
    }
}

/// A release of a repository. Only the fields the updater reads.
public struct Release: Decodable, Equatable, Sendable {
    public let tagName: String
    public let htmlUrl: URL
    public let draft: Bool
    public let prerelease: Bool
    public let assets: [ReleaseAsset]

    public init(tagName: String, htmlUrl: URL, draft: Bool = false, prerelease: Bool = false, assets: [ReleaseAsset]) {
        self.tagName = tagName
        self.htmlUrl = htmlUrl
        self.draft = draft
        self.prerelease = prerelease
        self.assets = assets
    }
}

extension GitHubClient {
    /// The latest published release. A repository that has none answers 404.
    public func latestRelease(of repository: String) async throws -> Release {
        try await get("repos/\(repository)/releases/latest").value
    }
}
