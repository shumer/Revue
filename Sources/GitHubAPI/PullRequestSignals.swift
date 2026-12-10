import Foundation

/// Where the review of a pull request stands, for a row of a list.
public enum ReviewStanding: Hashable, Sendable {
    case approved, changesRequested
    /// The branch rules ask for a review and nobody gave a verdict yet.
    case reviewRequired
}

/// What a list row says about a pull request beyond its own state: the checks, the review and the talk.
public struct PullRequestSignals: Hashable, Sendable {
    /// All checks of the last commit rolled into one. Nil when the commit has none.
    public let checks: CheckState?
    public let review: ReviewStanding?
    /// Every comment: on the conversation, on lines and in reviews.
    public let comments: Int
    /// Threads on lines that nobody resolved, among the first hundred threads.
    public let openThreads: Int

    public init(checks: CheckState?, review: ReviewStanding?, comments: Int = 0, openThreads: Int = 0) {
        self.checks = checks
        self.review = review
        self.comments = comments
        self.openThreads = openThreads
    }

    /// `rollup` is GitHub's `StatusState`, `decision` its `PullRequestReviewDecision` (nil when the branch
    /// asks for no review), `verdicts` the latest review state of each reviewer.
    init(rollup: String?, decision: String?, verdicts: [String], comments: Int = 0, openThreads: Int = 0) {
        self.comments = comments
        self.openThreads = openThreads
        checks = switch rollup {
        case "SUCCESS": .success
        case "FAILURE", "ERROR": .failure
        case "PENDING", "EXPECTED": .pending
        default: nil
        }
        // A repository without a required review has no decision, so the verdicts speak for themselves.
        if decision == "CHANGES_REQUESTED" || verdicts.contains("CHANGES_REQUESTED") {
            review = .changesRequested
        } else if decision == "APPROVED" || (decision == nil && verdicts.contains("APPROVED")) {
            review = .approved
        } else if decision == "REVIEW_REQUIRED" {
            review = .reviewRequired
        } else {
            review = nil
        }
    }
}

extension GitHubClient {
    /// The checks, the review and the comment counts of many pull requests in one request, keyed by node id.
    /// REST has no such thing: it would take two calls for every row of a list.
    public func signals(ofPullRequests ids: [String]) async throws -> [String: PullRequestSignals] {
        guard !ids.isEmpty else { return [:] }
        struct Variables: Encodable { let ids: [String] }
        struct Result: Decodable {
            struct Node: Decodable {
                struct Commits: Decodable {
                    struct Node: Decodable {
                        struct Commit: Decodable {
                            struct Rollup: Decodable { let state: String }
                            let statusCheckRollup: Rollup?
                        }
                        let commit: Commit
                    }
                    let nodes: [Node]
                }
                struct Reviews: Decodable {
                    struct Node: Decodable { let state: String }
                    let nodes: [Node]
                }
                // Nil for a node that is not a pull request.
                let id: String?
                let reviewDecision: String?
                let commits: Commits?
                let latestOpinionatedReviews: Reviews?
                struct Threads: Decodable {
                    struct Node: Decodable { let isResolved: Bool }
                    let nodes: [Node]
                }
                let totalCommentsCount: Int?
                let reviewThreads: Threads?
            }
            // A node the token cannot see comes back as null.
            let nodes: [Node?]
        }
        let query = """
            query($ids: [ID!]!) {
              nodes(ids: $ids) { ... on PullRequest {
                id reviewDecision
                commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
                latestOpinionatedReviews(first: 20) { nodes { state } }
                totalCommentsCount
                reviewThreads(first: 100) { nodes { isResolved } }
              } }
            }
            """
        let result: Result = try await graphQL(query, variables: Variables(ids: ids))
        var signals: [String: PullRequestSignals] = [:]
        for node in result.nodes {
            guard let node, let id = node.id else { continue }
            signals[id] = PullRequestSignals(rollup: node.commits?.nodes.last?.commit.statusCheckRollup?.state,
                                             decision: node.reviewDecision,
                                             verdicts: node.latestOpinionatedReviews?.nodes.map(\.state) ?? [],
                                             comments: node.totalCommentsCount ?? 0,
                                             openThreads: node.reviewThreads?.nodes.filter { !$0.isResolved }.count ?? 0)
        }
        return signals
    }
}
