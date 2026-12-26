import Foundation

public struct Owner: Codable, Hashable, Sendable {
    public let login: String
    public let avatarUrl: URL?

    public init(login: String, avatarUrl: URL? = nil) {
        self.login = login
        self.avatarUrl = avatarUrl
    }
}

/// Whose repositories are listed: the user or one organization.
public struct RepositoryScope: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case user, organization }

    public let kind: Kind
    public let login: String
    public let avatarUrl: URL?

    public init(kind: Kind, login: String, avatarUrl: URL? = nil) {
        self.kind = kind
        self.login = login
        self.avatarUrl = avatarUrl
    }
}

public struct Repository: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let fullName: String
    public let owner: Owner
    public let isPrivate: Bool
    public let description: String?
    public let defaultBranch: String
    public let fork: Bool
    public let archived: Bool
    public let pushedAt: Date?
    public let language: String?
    public let htmlUrl: URL

    enum CodingKeys: String, CodingKey {
        case id, name, fullName, owner, description, defaultBranch, fork, archived, pushedAt, language, htmlUrl
        case isPrivate = "private"
    }

    public init(id: Int, name: String, fullName: String, owner: Owner, isPrivate: Bool = false, description: String? = nil,
                defaultBranch: String = "main", fork: Bool = false, archived: Bool = false, pushedAt: Date? = nil,
                language: String? = nil, htmlUrl: URL) {
        self.id = id
        self.name = name
        self.fullName = fullName
        self.owner = owner
        self.isPrivate = isPrivate
        self.description = description
        self.defaultBranch = defaultBranch
        self.fork = fork
        self.archived = archived
        self.pushedAt = pushedAt
        self.language = language
        self.htmlUrl = htmlUrl
    }
}

public struct Branch: Codable, Hashable, Sendable {
    public struct Head: Codable, Hashable, Sendable {
        public let sha: String
    }

    public let name: String
    public let commit: Head
}

public struct GitTree: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let path: String
        /// "blob" for a file, "tree" for a directory, "commit" for a submodule.
        public let type: String
        public let sha: String
        public let size: Int?

        public init(path: String, type: String, sha: String = "", size: Int? = nil) {
            self.path = path
            self.type = type
            self.sha = sha
            self.size = size
        }
    }

    public let sha: String
    public let tree: [Entry]
    /// True when the repository has more entries than GitHub returns in one answer.
    public let truncated: Bool
}

public struct CommitSummary: Codable, Hashable, Identifiable, Sendable {
    public struct Details: Codable, Hashable, Sendable {
        public struct Signature: Codable, Hashable, Sendable {
            public let name: String?
            public let date: Date?
        }

        public let message: String
        public let author: Signature?
    }

    public let sha: String
    public let commit: Details
    /// The GitHub user, when the commit email is linked to an account.
    public let author: Owner?
    public let htmlUrl: URL

    public var id: String { sha }
    public var title: String { commit.message.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? "" }
}

/// Identifies a commit without needing the repository object.
public struct CommitRef: Codable, Hashable, Sendable {
    /// "owner/name".
    public let repository: String
    public let sha: String

    public init(repository: String, sha: String) {
        self.repository = repository
        self.sha = sha
    }
}

/// A commit with what it changed.
public struct CommitDetail: Decodable, Equatable, Sendable {
    public struct Stats: Decodable, Equatable, Sendable {
        public let additions: Int
        public let deletions: Int
    }

    public struct Parent: Decodable, Equatable, Sendable {
        public let sha: String
    }

    public let sha: String
    public let commit: CommitSummary.Details
    public let author: Owner?
    public let htmlUrl: URL
    public let stats: Stats?
    public let parents: [Parent]
    public let files: [PullRequestFile]?

    /// The message after its first line.
    public var body: String {
        let parts = commit.message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        return parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    public var title: String { commit.message.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? "" }
}

extension GitHubClient {
    /// Organizations the user belongs to. Ones that need SSO authorization are left out by GitHub.
    public func organizations(page: Int) async throws -> Page<Owner> {
        try await list("user/orgs", page: page)
    }

    /// Repositories of one owner, most recently pushed first.
    public func repositories(of scope: RepositoryScope, page: Int, perPage: Int = 30) async throws -> Page<Repository> {
        let sort = URLQueryItem(name: "sort", value: "pushed")
        switch scope.kind {
        case .user:
            return try await list("user/repos", query: [sort, URLQueryItem(name: "affiliation", value: "owner")], page: page, perPage: perPage)
        case .organization:
            return try await list("orgs/\(scope.login)/repos", query: [sort], page: page, perPage: perPage)
        }
    }

    /// Repositories of one owner whose name contains the text. Runs on GitHub, so it works for thousands.
    public func searchRepositories(in scope: RepositoryScope, name: String, page: Int, perPage: Int = 30) async throws -> Page<Repository> {
        try await searchRepositories(in: [scope], name: name, page: page, perPage: perPage)
    }

    /// Repositories of any of the owners whose name contains `name`. GitHub takes a query of at most
    /// 256 characters, so owners that do not fit are left out, the first ones kept.
    public func searchRepositories(in scopes: [RepositoryScope], name: String, page: Int, perPage: Int = 30) async throws -> Page<Repository> {
        var query = "\(name) in:name fork:true"
        for scope in scopes {
            let qualifier = " \(scope.kind == .user ? "user" : "org"):\(scope.login)"
            guard query.count + qualifier.count <= 256 else { break }
            query += qualifier
        }
        return try await search("repositories", query: query, page: page, perPage: perPage)
    }

    /// One page of a search endpoint, most recently updated first.
    func search<Item: Decodable & Sendable>(_ kind: String, query: String, page: Int, perPage: Int = 30) async throws -> Page<Item> {
        let items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "per_page", value: String(perPage)),
            URLQueryItem(name: "page", value: String(page))
        ]
        let response: GitHubResponse<SearchResult<Item>> = try await get("search/\(kind)", query: items)
        // GitHub search never returns more than the first 1000 results.
        let reachable = min(response.value.totalCount, 1000)
        return Page(items: response.value.items, hasNext: Self.hasNextPage(response.headers["Link"]),
                    pageCount: max(1, (reachable + perPage - 1) / perPage))
    }

    public func branches(of repository: Repository, page: Int) async throws -> Page<Branch> {
        try await list("repos/\(repository.fullName)/branches", page: page)
    }

    /// The names of the branches that contain the text, or the first ones when it is empty. GraphQL,
    /// because REST can only list branches, and a repository may have thousands.
    public func searchBranches(of repository: Repository, matching text: String, limit: Int = 50) async throws -> [String] {
        struct Variables: Encodable {
            let owner: String
            let name: String
            let text: String
            let limit: Int
        }
        struct Result: Decodable {
            struct Repository: Decodable {
                struct Refs: Decodable {
                    struct Node: Decodable { let name: String }
                    let nodes: [Node]
                }
                let refs: Refs?
            }
            let repository: Repository?
        }
        let (owner, name) = try Self.ownerAndName(repository.fullName)
        let query = """
            query($owner: String!, $name: String!, $text: String!, $limit: Int!) {
              repository(owner: $owner, name: $name) { refs(refPrefix: "refs/heads/", query: $text, first: $limit) { nodes { name } } }
            }
            """
        let result: Result = try await graphQL(query, variables: Variables(owner: owner, name: name, text: text, limit: limit))
        // A repository the token cannot see comes back as null, not as an error.
        guard let refs = result.repository?.refs else { throw GitHubError.http(status: 404, message: nil) }
        return refs.nodes.map(\.name)
    }

    /// The whole file tree of a branch, tag or commit in one call.
    public func tree(of repository: Repository, ref: String) async throws -> GitTree {
        try await get("repos/\(repository.fullName)/git/trees/\(ref)", query: [URLQueryItem(name: "recursive", value: "1")]).value
    }

    public func fileData(in repository: Repository, path: String, ref: String) async throws -> Data {
        try await getData("repos/\(repository.fullName)/contents/\(path)", query: [URLQueryItem(name: "ref", value: ref)],
                          accept: "application/vnd.github.raw+json")
    }

    /// The history of a branch, or of one file or folder in it when `path` is given.
    public func commits(of repository: Repository, ref: String, path: String? = nil, page: Int, perPage: Int = 50) async throws -> Page<CommitSummary> {
        var query = [URLQueryItem(name: "sha", value: ref)]
        if let path { query.append(URLQueryItem(name: "path", value: path)) }
        return try await list("repos/\(repository.fullName)/commits", query: query, page: page, perPage: perPage)
    }

    /// One commit with the files it changed. GitHub sends the first 300 files.
    public func commit(_ ref: CommitRef) async throws -> CommitDetail {
        try await get("repos/\(ref.repository)/commits/\(ref.sha)").value
    }

    /// Splits "owner/name" for GraphQL, which takes the two separately.
    static func ownerAndName(_ fullName: String) throws -> (owner: String, name: String) {
        let parts = fullName.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw GitHubError.invalidResponse }
        return (parts[0], parts[1])
    }
}

struct SearchResult<Item: Decodable & Sendable>: Decodable, Sendable {
    let totalCount: Int
    let items: [Item]
}
