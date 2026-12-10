import Foundation

/// Identifies a pull request without needing the repository object.
public struct PullRequestRef: Codable, Hashable, Sendable {
    /// "owner/name".
    public let repository: String
    public let number: Int

    public init(repository: String, number: Int) {
        self.repository = repository
        self.number = number
    }
}

public enum PullRequestStatus: Sendable {
    case open, draft, merged, closed

    init(state: String, draft: Bool?, isMerged: Bool) {
        if isMerged {
            self = .merged
        } else if state == "closed" {
            self = .closed
        } else if draft == true {
            self = .draft
        } else {
            self = .open
        }
    }
}

public enum PullRequestFilter: String, CaseIterable, Sendable {
    case open, closed, all
}

public struct IssueLabel: Codable, Hashable, Sendable {
    public let name: String
    /// Six hex digits, no "#".
    public let color: String
}

/// A row of any pull request list, whichever endpoint it came from.
public struct PullRequestSummary: Hashable, Identifiable, Sendable {
    public let ref: PullRequestRef
    public let title: String
    public let status: PullRequestStatus
    public let author: Owner?
    public let updatedAt: Date
    public let labels: [IssueLabel]
    /// The id GraphQL knows the pull request by.
    public let nodeID: String?
    /// The checks and the review. They come from a second request, so a row can be without them.
    public var signals: PullRequestSignals?

    public var id: PullRequestRef { ref }

    public init(ref: PullRequestRef, title: String, status: PullRequestStatus, author: Owner?, updatedAt: Date, labels: [IssueLabel] = [],
                nodeID: String? = nil, signals: PullRequestSignals? = nil) {
        self.nodeID = nodeID
        self.signals = signals
        self.ref = ref
        self.title = title
        self.status = status
        self.author = author
        self.updatedAt = updatedAt
        self.labels = labels
    }
}

public struct PullRequest: Decodable, Equatable, Sendable {
    public struct Side: Decodable, Equatable, Sendable {
        public let ref: String
        public let sha: String
        /// "owner:branch", which also names the fork a branch lives in.
        public let label: String?
        /// Nil when the fork the branch lived in was deleted.
        public let repo: RepositoryName?
    }

    public struct RepositoryName: Decodable, Equatable, Sendable {
        public let fullName: String
    }

    public let number: Int
    public let nodeId: String?
    public let title: String
    public let state: String
    public let draft: Bool?
    public let user: Owner?
    public let body: String?
    public let createdAt: Date
    public let updatedAt: Date
    public let mergedAt: Date?
    public let htmlUrl: URL
    public let head: Side
    public let base: Side
    public let labels: [IssueLabel]
    /// People whose review was asked for and who have not reviewed yet.
    public let requestedReviewers: [Owner]?
    // The fields below come only with a single pull request, not with a list.
    public let commits: Int?
    public let additions: Int?
    public let deletions: Int?
    public let changedFiles: Int?
    /// Nil while GitHub is still computing it.
    public let mergeable: Bool?
    public let mergeableState: String?

    public var status: PullRequestStatus {
        PullRequestStatus(state: state, draft: draft, isMerged: mergedAt != nil)
    }

    func summary(in repository: String) -> PullRequestSummary {
        PullRequestSummary(ref: PullRequestRef(repository: repository, number: number), title: title, status: status, author: user,
                           updatedAt: updatedAt, labels: labels, nodeID: nodeId)
    }
}

/// A pull request as the issue search returns it.
struct PullRequestSearchItem: Decodable, Sendable {
    struct Links: Decodable, Sendable {
        let mergedAt: Date?
    }

    let number: Int
    let nodeId: String?
    let title: String
    let state: String
    let draft: Bool?
    let user: Owner?
    let updatedAt: Date
    let repositoryUrl: URL
    let pullRequest: Links?
    let labels: [IssueLabel]

    var summary: PullRequestSummary {
        // The URL ends in "/repos/{owner}/{name}".
        let repository = repositoryUrl.pathComponents.suffix(2).joined(separator: "/")
        return PullRequestSummary(ref: PullRequestRef(repository: repository, number: number), title: title,
                                  status: PullRequestStatus(state: state, draft: draft, isMerged: pullRequest?.mergedAt != nil),
                                  author: user, updatedAt: updatedAt, labels: labels, nodeID: nodeId)
    }
}

public struct IssueComment: Decodable, Equatable, Sendable {
    public let id: Int
    public let user: Owner?
    public let body: String?
    public let createdAt: Date
    public let htmlUrl: URL
}

public struct Review: Decodable, Equatable, Sendable {
    public let id: Int
    public let user: Owner?
    public let body: String?
    /// APPROVED, CHANGES_REQUESTED, COMMENTED, DISMISSED or PENDING.
    public let state: String
    /// Nil for a review that was not submitted yet.
    public let submittedAt: Date?
    public let htmlUrl: URL
}

/// Something that happened to a pull request and is neither a comment, a review nor a commit:
/// a label, a review request, a force push. Which of the optional fields is set depends on `event`.
public struct IssueEvent: Decodable, Equatable, Sendable {
    public struct Team: Decodable, Equatable, Sendable {
        public let name: String
    }

    public struct Rename: Decodable, Equatable, Sendable {
        public let from: String
        public let to: String
    }

    public let id: Int
    public let event: String
    public let actor: Owner?
    public let createdAt: Date
    public let label: IssueLabel?
    public let assignee: Owner?
    public let requestedReviewer: Owner?
    public let requestedTeam: Team?
    public let rename: Rename?
}

extension GitHubClient {
    /// Pull requests of one repository, most recently updated first.
    public func pullRequests(in repository: String, filter: PullRequestFilter, page: Int) async throws -> Page<PullRequestSummary> {
        let query = [
            URLQueryItem(name: "state", value: filter.rawValue),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "direction", value: "desc")
        ]
        let result: Page<PullRequest> = try await list("repos/\(repository)/pulls", query: query, page: page, perPage: 30)
        return Page(items: result.items.map { $0.summary(in: repository) }, hasNext: result.hasNext, pageCount: result.pageCount)
    }

    /// Pull requests across repositories. The query uses GitHub search syntax; "is:pr" is added here.
    public func searchPullRequests(_ query: String, page: Int) async throws -> Page<PullRequestSummary> {
        let result: Page<PullRequestSearchItem> = try await search("issues", query: "is:pr \(query)", page: page)
        return Page(items: result.items.map(\.summary), hasNext: result.hasNext, pageCount: result.pageCount)
    }

    public func pullRequest(_ ref: PullRequestRef) async throws -> PullRequest {
        try await get("repos/\(ref.repository)/pulls/\(ref.number)").value
    }

    /// Comments of the conversation, oldest first. Inline review comments are a separate endpoint.
    /// Like the three lists below: all of it, up to 500, and `hasNext` says that there is more.
    public func issueComments(of ref: PullRequestRef) async throws -> Page<IssueComment> {
        try await listAll("repos/\(ref.repository)/issues/\(ref.number)/comments")
    }

    public func reviews(of ref: PullRequestRef) async throws -> Page<Review> {
        try await listAll("repos/\(ref.repository)/pulls/\(ref.number)/reviews")
    }

    /// Labels, review requests, force pushes and the like, oldest first.
    public func events(of ref: PullRequestRef) async throws -> Page<IssueEvent> {
        try await listAll("repos/\(ref.repository)/issues/\(ref.number)/events")
    }

    /// GitHub itself lists at most 250 commits of a pull request.
    public func commits(of ref: PullRequestRef) async throws -> Page<CommitSummary> {
        try await listAll("repos/\(ref.repository)/pulls/\(ref.number)/commits")
    }
}
