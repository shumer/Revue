import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct CommentsTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)

    @Test func eachKindOfTextIsChangedAtItsOwnAddress() async throws {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/issues/comments/1": .init(body: "{}"),
            "/repos/octo/revue/pulls/comments/2": .init(body: "{}"),
            "/repos/octo/revue/pulls/7/reviews/3": .init(body: "{}")
        ])
        let client = GitHubClient(token: "t", transport: transport)
        for id in [CommentID.conversation(1), .line(2), .review(3)] { try await client.editComment(id, in: ref, body: "Better") }
        #expect(transport.requests.map(\.httpMethod) == ["PATCH", "PATCH", "PUT"])
        #expect(transport.requests.map { $0.url?.path() } == ["/repos/octo/revue/issues/comments/1", "/repos/octo/revue/pulls/comments/2",
                                                              "/repos/octo/revue/pulls/7/reviews/3"])
        #expect(transport.requests.allSatisfy { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } == #"{"body":"Better"}"# })
    }

    @Test func commentsAreDeletedAndARefusalIsAnError() async throws {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/issues/comments/1": .init(status: 204, body: ""),
            "/repos/octo/revue/pulls/comments/2": .init(status: 403, body: #"{"message": "Forbidden"}"#)
        ])
        let client = GitHubClient(token: "t", transport: transport)
        try await client.deleteComment(.conversation(1), in: ref)
        #expect(transport.requests.last?.httpMethod == "DELETE")
        await #expect(throws: GitHubError.http(status: 403, message: "Forbidden")) { try await client.deleteComment(.line(2), in: ref) }
        #expect(CommentID.conversation(1).canBeDeleted && CommentID.line(1).canBeDeleted && !CommentID.review(1).canBeDeleted)
    }
}
