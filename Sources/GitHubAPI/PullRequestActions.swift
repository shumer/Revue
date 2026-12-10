import Foundation

public enum MergeMethod: String, Codable, CaseIterable, Sendable {
    case merge, squash, rebase
}

/// What a repository allows when merging.
public struct MergeSettings: Decodable, Equatable, Sendable {
    public let allowMergeCommit: Bool?
    public let allowSquashMerge: Bool?
    public let allowRebaseMerge: Bool?
    /// GitHub deletes the head branch itself after a merge.
    public let deleteBranchOnMerge: Bool?

    /// The allowed methods. GitHub leaves the fields out for tokens without push access; then all are offered
    /// and GitHub decides.
    public var methods: [MergeMethod] {
        let allowed: [(MergeMethod, Bool?)] = [(.merge, allowMergeCommit), (.squash, allowSquashMerge), (.rebase, allowRebaseMerge)]
        let known = allowed.filter { $0.1 == true }.map(\.0)
        return known.isEmpty ? MergeMethod.allCases : known
    }
}

/// A repository together with the one it was forked from.
public struct RepositoryFamily: Decodable, Equatable, Sendable {
    public let repository: Repository
    /// Nil for a repository that is not a fork.
    public let parent: Repository?

    private enum CodingKeys: String, CodingKey { case parent }

    public init(from decoder: any Decoder) throws {
        repository = try Repository(from: decoder)
        parent = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Repository.self, forKey: .parent)
    }
}

/// What a new pull request is made of.
public struct NewPullRequest: Encodable, Equatable, Sendable {
    public let title: String
    /// The branch with the changes. "owner:branch" when it lives in a fork.
    public let head: String
    /// The branch the changes go into.
    public let base: String
    public let body: String?
    public let draft: Bool

    public init(title: String, head: String, base: String, body: String?, draft: Bool) {
        self.title = title
        self.head = head
        self.base = base
        self.body = body
        self.draft = draft
    }
}

extension GitHubClient {
    public func createPullRequest(_ new: NewPullRequest, in repository: String) async throws -> PullRequest {
        try await send(.post, "repos/\(repository)/pulls", body: new)
    }

    /// Adds a comment to the conversation of a pull request, not tied to a line. Everyone subscribed is notified.
    public func comment(on ref: PullRequestRef, body: String) async throws -> IssueComment {
        struct Payload: Encodable { let body: String }
        return try await send(.post, "repos/\(ref.repository)/issues/\(ref.number)/comments", body: Payload(body: body))
    }

    /// Closes or reopens a pull request and returns it as GitHub now has it.
    public func setOpen(_ open: Bool, pullRequest ref: PullRequestRef) async throws -> PullRequest {
        struct Payload: Encodable { let state: String }
        return try await send(.patch, "repos/\(ref.repository)/pulls/\(ref.number)", body: Payload(state: open ? "open" : "closed"))
    }

    /// Turns a pull request into a draft or marks it ready for review, and returns whether it is a draft now.
    /// REST has no call for this; GraphQL wants the node id of the pull request.
    public func setDraft(_ draft: Bool, pullRequestID: String) async throws -> Bool {
        struct Variables: Encodable { let id: String }
        struct Result: Decodable {
            struct Payload: Decodable {
                struct PullRequest: Decodable { let isDraft: Bool }
                let pullRequest: PullRequest?
            }
            let change: Payload?
        }
        let mutation = draft ? "convertPullRequestToDraft" : "markPullRequestReadyForReview"
        let query = "mutation($id: ID!) { change: \(mutation)(input: {pullRequestId: $id}) { pullRequest { isDraft } } }"
        let result: Result = try await graphQL(query, variables: Variables(id: pullRequestID))
        guard let state = result.change?.pullRequest?.isDraft else { throw GitHubError.invalidResponse }
        return state
    }

    /// A repository with its parent, to find where a fork's pull requests go.
    public func repositoryFamily(of repository: String) async throws -> RepositoryFamily {
        try await get("repos/\(repository)").value
    }

    public func mergeSettings(of repository: String) async throws -> MergeSettings {
        try await get("repos/\(repository)").value
    }

    /// Merges a pull request. `sha` is the head commit the user saw; GitHub refuses when the branch moved since.
    public func merge(_ ref: PullRequestRef, method: MergeMethod, sha: String) async throws {
        struct Payload: Encodable {
            let mergeMethod: MergeMethod
            let sha: String
        }
        try await send(.put, "repos/\(ref.repository)/pulls/\(ref.number)/merge", body: Payload(mergeMethod: method, sha: sha))
    }

    /// Deletes a branch. `repository` is where the branch lives, which for a fork is not the pull request's repository.
    public func deleteBranch(_ name: String, in repository: String) async throws {
        try await delete("repos/\(repository)/git/refs/heads/\(name)")
    }

    /// People who can be asked for a review: those who can be assigned in the repository.
    public func reviewerCandidates(in repository: String, page: Int) async throws -> Page<Owner> {
        try await list("repos/\(repository)/assignees", page: page)
    }

    /// Asks people for a review, or takes the request back. GitHub notifies them.
    public func setReviewRequested(_ requested: Bool, logins: [String], for ref: PullRequestRef) async throws {
        struct Payload: Encodable { let reviewers: [String] }
        try await send(requested ? .post : .delete, "repos/\(ref.repository)/pulls/\(ref.number)/requested_reviewers",
                       body: Payload(reviewers: logins))
    }
}
