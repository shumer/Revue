import Foundation

/// A file changed by a pull request.
public struct PullRequestFile: Decodable, Hashable, Identifiable, Sendable {
    public let filename: String
    /// added, removed, modified, renamed, copied, changed or unchanged.
    public let status: String
    public let additions: Int
    public let deletions: Int
    /// The unified diff. GitHub leaves it out for binary files and for very large changes.
    public let patch: String?
    public let previousFilename: String?
    public let blobUrl: URL?

    public var id: String { filename }
}

/// Which version of a file a line number refers to.
public enum DiffSide: String, Codable, Sendable {
    /// The file before the change; deleted lines live here.
    case left = "LEFT"
    /// The file after the change; added and unchanged lines live here.
    case right = "RIGHT"
}

/// A conversation attached to one line of a pull request.
public struct ReviewThread: Decodable, Equatable, Identifiable, Sendable {
    public struct Comment: Decodable, Equatable, Identifiable, Sendable {
        /// The REST id, needed to reply.
        public let databaseId: Int?
        public let body: String
        public let createdAt: Date
        public let url: URL
        public let author: Owner?
        /// The review this comment was sent with.
        let pullRequestReview: ReviewID?
        /// The part of the diff the comment was written on, up to its line.
        public let diffHunk: String?

        public var id: URL { url }
        /// What to change or delete. Nil for a comment GitHub gives no number for.
        public var commentID: CommentID? { databaseId.map(CommentID.line) }
    }

    struct ReviewID: Decodable, Equatable, Sendable {
        let databaseId: Int?
    }

    struct Comments: Decodable, Equatable, Sendable {
        let nodes: [Comment]
    }

    public let id: String
    public let isResolved: Bool
    /// The code under the thread has changed since it was written.
    public let isOutdated: Bool
    public let path: String
    /// Nil when the line is no longer part of the diff.
    public let line: Int?
    public let diffSide: DiffSide
    public let viewerCanResolve: Bool
    public let viewerCanUnresolve: Bool
    let comments: Comments

    public var replies: [Comment] { comments.nodes }
    /// The review that started the thread; the conversation shows the thread under it.
    public var reviewID: Int? { replies.first?.pullRequestReview?.databaseId }
}

public enum ReviewEvent: String, Codable, CaseIterable, Sendable {
    case comment = "COMMENT"
    case approve = "APPROVE"
    case requestChanges = "REQUEST_CHANGES"
}

/// A comment that goes out together with a review.
public struct ReviewCommentDraft: Codable, Equatable, Sendable {
    public let path: String
    public let line: Int
    public let side: DiffSide
    public let body: String

    public init(path: String, line: Int, side: DiffSide, body: String) {
        self.path = path
        self.line = line
        self.side = side
        self.body = body
    }
}

extension GitHubClient {
    /// One page of the files a pull request changes. GitHub returns at most 3000 files in total.
    public func files(of ref: PullRequestRef, page: Int) async throws -> Page<PullRequestFile> {
        try await list("repos/\(ref.repository)/pulls/\(ref.number)/files", page: page)
    }

    /// One page of review threads with their comments. REST has no notion of a thread or of "resolved".
    public func reviewThreads(of ref: PullRequestRef, after cursor: String?) async throws -> (threads: [ReviewThread], next: String?) {
        struct Variables: Encodable {
            let owner: String
            let name: String
            let number: Int
            let after: String?
        }
        struct Result: Decodable {
            struct Repository: Decodable {
                struct PullRequest: Decodable {
                    struct Threads: Decodable {
                        struct PageInfo: Decodable {
                            let hasNextPage: Bool
                            let endCursor: String?
                        }
                        let pageInfo: PageInfo
                        let nodes: [ReviewThread]
                    }
                    let reviewThreads: Threads
                }
                let pullRequest: PullRequest?
            }
            let repository: Repository?
        }
        let (owner, name) = try Self.ownerAndName(ref.repository)
        let query = """
            query($owner: String!, $name: String!, $number: Int!, $after: String) {
              repository(owner: $owner, name: $name) { pullRequest(number: $number) {
                reviewThreads(first: 50, after: $after) {
                  pageInfo { hasNextPage endCursor }
                  nodes { id isResolved isOutdated path line diffSide viewerCanResolve viewerCanUnresolve
                    comments(first: 100) { nodes { databaseId body createdAt url diffHunk author { login avatarUrl }
                      pullRequestReview { databaseId } } } }
                } } }
            }
            """
        let result: Result = try await graphQL(query, variables: Variables(owner: owner, name: name, number: ref.number, after: cursor))
        // A repository the token cannot see comes back as null, not as an error.
        guard let threads = result.repository?.pullRequest?.reviewThreads else { throw GitHubError.http(status: 404, message: nil) }
        return (threads.nodes, threads.pageInfo.hasNextPage ? threads.pageInfo.endCursor : nil)
    }

    /// Marks a thread resolved or open again and returns its new state.
    public func setResolved(_ resolved: Bool, threadID: String) async throws -> Bool {
        struct Variables: Encodable { let id: String }
        struct Result: Decodable {
            struct Payload: Decodable {
                struct Thread: Decodable { let isResolved: Bool }
                let thread: Thread?
            }
            let change: Payload?
        }
        let mutation = resolved ? "resolveReviewThread" : "unresolveReviewThread"
        let query = "mutation($id: ID!) { change: \(mutation)(input: {threadId: $id}) { thread { isResolved } } }"
        let result: Result = try await graphQL(query, variables: Variables(id: threadID))
        guard let state = result.change?.thread?.isResolved else { throw GitHubError.invalidResponse }
        return state
    }

    /// Submits a review: a verdict, an optional summary and the inline comments, in one request.
    public func submitReview(of ref: PullRequestRef, commitID: String, event: ReviewEvent, body: String,
                             comments: [ReviewCommentDraft]) async throws -> Review {
        struct Payload: Encodable {
            let commitId: String
            let event: ReviewEvent
            let body: String?
            let comments: [ReviewCommentDraft]
        }
        let payload = Payload(commitId: commitID, event: event, body: body.isEmpty ? nil : body, comments: comments)
        return try await send(.post, "repos/\(ref.repository)/pulls/\(ref.number)/reviews", body: payload)
    }

    /// Adds a reply to a thread. `commentID` is the REST id of any comment in it.
    public func reply(to commentID: Int, in ref: PullRequestRef, body: String) async throws {
        struct Payload: Encodable { let body: String }
        try await send(.post, "repos/\(ref.repository)/pulls/\(ref.number)/comments/\(commentID)/replies", body: Payload(body: body))
    }
}
