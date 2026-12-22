import Foundation

/// One file attached to a release.
public struct ReleaseAsset: Decodable, Hashable, Sendable {
    /// Nil only for an asset built by hand, as the tests of the updater do.
    public let id: Int?
    public let name: String
    public let browserDownloadUrl: URL
    public let size: Int

    public init(id: Int? = nil, name: String, browserDownloadUrl: URL, size: Int) {
        self.id = id
        self.name = name
        self.browserDownloadUrl = browserDownloadUrl
        self.size = size
    }
}

/// A release of a repository. The updater reads the tag and the assets; the Releases tab reads the rest.
public struct Release: Decodable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let tagName: String
    public let htmlUrl: URL
    public let draft: Bool
    public let prerelease: Bool
    public let assets: [ReleaseAsset]
    public let name: String?
    public let body: String?
    public let author: Owner?
    /// The branch or commit the tag was made from.
    public let targetCommitish: String?
    public let createdAt: Date?
    /// Nil for a draft.
    public let publishedAt: Date?
    /// Where files are sent to, as a URI template: "https://uploads.github.com/.../assets{?name,label}".
    public let uploadUrl: String?
    /// Whether GitHub shows this one as the latest. Not part of a release; the list adds it.
    public var isLatest: Bool?
    /// How the workflows this release started ended. Not part of a release either; nil when it started none
    /// or they are not known.
    public var build: CheckState?

    /// Only what GitHub sends; the two marks above are added by the list.
    private enum CodingKeys: String, CodingKey {
        case id, tagName, htmlUrl, draft, prerelease, assets, name, body, author, targetCommitish, createdAt, publishedAt, uploadUrl
    }

    public init(id: Int = 0, tagName: String, htmlUrl: URL, draft: Bool = false, prerelease: Bool = false, assets: [ReleaseAsset],
                name: String? = nil, body: String? = nil, author: Owner? = nil, targetCommitish: String? = nil,
                createdAt: Date? = nil, publishedAt: Date? = nil, uploadUrl: String? = nil) {
        self.id = id
        self.tagName = tagName
        self.htmlUrl = htmlUrl
        self.draft = draft
        self.prerelease = prerelease
        self.assets = assets
        self.name = name
        self.body = body
        self.author = author
        self.targetCommitish = targetCommitish
        self.createdAt = createdAt
        self.publishedAt = publishedAt
        self.uploadUrl = uploadUrl
    }
}

public struct Tag: Decodable, Hashable, Sendable {
    public let name: String
}

/// What a release is made of when it is created or changed.
public struct ReleaseDraft: Encodable, Equatable, Sendable {
    public let tagName: String
    /// The branch a new tag is made from. Nil keeps the tag where it is, or lets GitHub take the default branch.
    public let targetCommitish: String?
    public let name: String
    public let body: String
    public let draft: Bool
    public let prerelease: Bool

    public init(tagName: String, targetCommitish: String?, name: String, body: String, draft: Bool, prerelease: Bool) {
        self.tagName = tagName
        self.targetCommitish = targetCommitish
        self.name = name
        self.body = body
        self.draft = draft
        self.prerelease = prerelease
    }
}

/// The title and the description GitHub writes for a release from the pull requests merged since the one before.
public struct ReleaseNotes: Decodable, Equatable, Sendable {
    public let name: String
    public let body: String
}

extension GitHubClient {
    /// The latest published release. A repository that has none answers 404.
    public func latestRelease(of repository: String) async throws -> Release {
        try await get("repos/\(repository)/releases/latest").value
    }

    /// The releases of a repository, newest first. Drafts are included for a token that may write.
    public func releases(of repository: String, page: Int) async throws -> Page<Release> {
        try await list("repos/\(repository)/releases", page: page, perPage: 30)
    }

    public func release(_ id: Int, in repository: String) async throws -> Release {
        try await get("repos/\(repository)/releases/\(id)").value
    }

    public func tags(of repository: String, page: Int) async throws -> Page<Tag> {
        try await list("repos/\(repository)/tags", page: page)
    }

    /// Asks GitHub for the notes of a release that is not made yet. `previousTag` nil lets GitHub pick
    /// the release before.
    public func generateReleaseNotes(in repository: String, tag: String, target: String?, previousTag: String?) async throws -> ReleaseNotes {
        struct Payload: Encodable {
            let tagName: String
            let targetCommitish: String?
            let previousTagName: String?
        }
        return try await send(.post, "repos/\(repository)/releases/generate-notes",
                              body: Payload(tagName: tag, targetCommitish: target, previousTagName: previousTag))
    }

    /// Creates a release, and its tag when the tag does not exist. Publishing notifies the watchers.
    public func createRelease(_ draft: ReleaseDraft, in repository: String) async throws -> Release {
        try await send(.post, "repos/\(repository)/releases", body: draft)
    }

    public func updateRelease(_ id: Int, to draft: ReleaseDraft, in repository: String) async throws -> Release {
        try await send(.patch, "repos/\(repository)/releases/\(id)", body: draft)
    }

    /// Deletes the release. Its tag stays.
    public func deleteRelease(_ id: Int, in repository: String) async throws {
        try await delete("repos/\(repository)/releases/\(id)")
    }

    /// Attaches a file to a release. A name the release already has is refused by GitHub.
    public func uploadAsset(_ data: Data, name: String, contentType: String, to release: Release) async throws -> ReleaseAsset {
        // The address comes as a URI template; the part in braces names the query it takes.
        guard let address = release.uploadUrl?.split(separator: "{").first, let url = URL(string: String(address)) else {
            throw GitHubError.invalidResponse
        }
        return try await upload(data, contentType: contentType, to: url, query: [URLQueryItem(name: "name", value: name)])
    }

    /// The bytes of an attached file. Asked from the API, because the public address of a file in a
    /// private repository takes no token.
    public func assetData(_ id: Int, in repository: String) async throws -> Data {
        try await getData("repos/\(repository)/releases/assets/\(id)", accept: "application/octet-stream")
    }
}
