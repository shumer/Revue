import Foundation

/// Which text of a pull request conversation is meant. GitHub keeps the three apart, each with its own address.
public enum CommentID: Equatable, Sendable {
    /// A comment on the pull request as a whole.
    case conversation(Int)
    /// A comment on a line, or a reply under one.
    case line(Int)
    /// The summary of a submitted review.
    case review(Int)

    /// GitHub never deletes a review that was submitted.
    public var canBeDeleted: Bool {
        if case .review = self { false } else { true }
    }

    func path(in ref: PullRequestRef) -> String {
        switch self {
        case .conversation(let id): "repos/\(ref.repository)/issues/comments/\(id)"
        case .line(let id): "repos/\(ref.repository)/pulls/comments/\(id)"
        case .review(let id): "repos/\(ref.repository)/pulls/\(ref.number)/reviews/\(id)"
        }
    }
}

extension GitHubClient {
    private struct TextPayload: Encodable { let body: String }

    /// Replaces the text of a comment or of the summary of a review. The verdict of a review does not change.
    public func editComment(_ id: CommentID, in ref: PullRequestRef, body: String) async throws {
        // The summary of a review is the one of the three that GitHub changes with PUT.
        let method: HTTPMethod = if case .review = id { .put } else { .patch }
        try await send(method, id.path(in: ref), body: TextPayload(body: body))
    }

    /// Deletes a comment for good.
    public func deleteComment(_ id: CommentID, in ref: PullRequestRef) async throws {
        try await delete(id.path(in: ref))
    }

    /// Replaces the description of a pull request and returns it as GitHub now has it.
    public func setDescription(_ body: String, of ref: PullRequestRef) async throws -> PullRequest {
        try await send(.patch, "repos/\(ref.repository)/pulls/\(ref.number)", body: TextPayload(body: body))
    }
}
