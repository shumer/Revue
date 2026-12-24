import Foundation

/// How deep a Copilot code review goes. GitHub offers no choice of a model, only this.
public enum CopilotEffort: String, CaseIterable, Sendable {
    case lite = "LITE"
    case balanced = "BALANCED"
    case max = "MAX"
    case adaptive = "ADAPTIVE"
}

/// Where Copilot stands as a reviewer of one pull request.
public struct CopilotReview: Equatable, Sendable {
    /// The login GitHub gives the reviews Copilot writes.
    public static let login = "copilot-pull-request-reviewer[bot]"

    /// A review was asked for and has not come yet.
    public let isRequested: Bool
    /// The efforts this repository allows, in the order GitHub shows them. Empty when it allows none.
    public let efforts: [CopilotEffort]
    /// The effort a review gets when none is chosen.
    public let defaultEffort: CopilotEffort?

    public init(isRequested: Bool, efforts: [CopilotEffort], defaultEffort: CopilotEffort?) {
        self.isRequested = isRequested
        self.efforts = efforts
        self.defaultEffort = defaultEffort
    }
}

/// GitHub answered a request for a Copilot review and did not take it.
public struct CopilotReviewRefusal: Error, Equatable, Sendable {
    /// GitHub's code for the reason, for example NO_QUOTA_REMAINING. Nil when it gave none.
    public let reason: String?

    public init(reason: String?) {
        self.reason = reason
    }

    /// True when no pull request of this repository can get a Copilot review.
    public var isForRepository: Bool {
        reason == "REPOSITORY_INELIGIBLE" || reason == "APP_NOT_INSTALLED"
    }
}

extension GitHubClient {
    /// Whether Copilot is asked to review this pull request, and the efforts it can be asked with.
    /// REST leaves bots out of the requested reviewers, so this is GraphQL.
    public func copilotReview(of ref: PullRequestRef) async throws -> CopilotReview {
        struct Variables: Encodable {
            let owner: String
            let name: String
            let number: Int
        }
        struct Result: Decodable {
            struct Repository: Decodable {
                struct Settings: Decodable {
                    struct Effort: Decodable { let effective: String? }
                    let availableReviewEfforts: [String]?
                    let reviewEffort: Effort?
                }
                struct PullRequest: Decodable {
                    struct Requests: Decodable {
                        struct Node: Decodable {
                            struct Reviewer: Decodable { let login: String? }
                            let requestedReviewer: Reviewer?
                        }
                        let nodes: [Node]
                    }
                    let reviewRequests: Requests
                }
                let repositoryCopilotCodeReviewSettings: Settings?
                let pullRequest: PullRequest?
            }
            let repository: Repository?
        }
        let (owner, name) = try Self.ownerAndName(ref.repository)
        let query = """
            query($owner: String!, $name: String!, $number: Int!) {
              repository(owner: $owner, name: $name) {
                repositoryCopilotCodeReviewSettings { availableReviewEfforts reviewEffort { effective } }
                pullRequest(number: $number) {
                  reviewRequests(first: 100) { nodes { requestedReviewer { ... on Bot { login } } } }
                } }
            }
            """
        let result: Result = try await graphQL(query, variables: Variables(owner: owner, name: name, number: ref.number))
        // A repository the token cannot see comes back as null, not as an error.
        guard let repository = result.repository, let pullRequest = repository.pullRequest else {
            throw GitHubError.http(status: 404, message: nil)
        }
        let settings = repository.repositoryCopilotCodeReviewSettings
        // In GraphQL the bot has no "[bot]" at the end of its login.
        let bot = CopilotReview.login.replacing("[bot]", with: "")
        return CopilotReview(isRequested: pullRequest.reviewRequests.nodes.contains { $0.requestedReviewer?.login == bot },
                             // An effort this app does not know yet is left out, not an error.
                             efforts: (settings?.availableReviewEfforts ?? []).compactMap(CopilotEffort.init),
                             defaultEffort: settings?.reviewEffort?.effective.flatMap(CopilotEffort.init))
    }

    /// Asks Copilot for a review of a pull request. `pullRequestID` is the node id of the pull request.
    public func requestCopilotReview(pullRequestID: String, effort: CopilotEffort) async throws {
        struct Variables: Encodable {
            let id: String
            let effort: String
        }
        struct Result: Decodable {
            struct Answer: Decodable {
                let success: Bool?
                let failureReason: String?
            }
            let request: Answer?
        }
        let query = """
            mutation($id: ID!, $effort: CopilotCodeReviewEffort) {
              request: requestCopilotCodeReview(input: {pullRequestId: $id, reviewEffort: $effort}) { success failureReason }
            }
            """
        let result: Result = try await graphQL(query, variables: Variables(id: pullRequestID, effort: effort.rawValue))
        guard let answer = result.request else { throw GitHubError.invalidResponse }
        guard answer.success == true else { throw CopilotReviewRefusal(reason: answer.failureReason) }
    }
}
