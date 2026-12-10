import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct PullRequestActionsTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)
    private let pullJSON = """
        {"number": 8, "title": "Add pager", "state": "open", "draft": true, "user": {"login": "octo"}, "body": null,
         "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-02T10:00:00Z", "merged_at": null,
         "html_url": "https://github.com/octo/revue/pull/8", "labels": [], "requested_reviewers": [{"login": "ann"}],
         "head": {"ref": "pager", "sha": "abc", "repo": {"full_name": "octo/revue"}}, "base": {"ref": "main", "sha": "def", "repo": null}}
        """

    private func sent(_ request: URLRequest?) throws -> [String: Any] {
        let data = try #require(request?.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func createsPullRequest() async throws {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls": .init(status: 201, body: pullJSON)])
        let new = NewPullRequest(title: "Add pager", head: "pager", base: "main", body: nil, draft: true)
        let created = try await GitHubClient(token: "t", transport: transport).createPullRequest(new, in: "octo/revue")

        #expect(created.number == 8 && created.status == .draft)
        #expect(created.requestedReviewers?.map(\.login) == ["ann"])
        #expect(created.head.repo?.fullName == "octo/revue" && created.base.repo == nil)
        let body = try sent(transport.requests.first)
        #expect(transport.requests.first?.httpMethod == "POST")
        #expect(body["head"] as? String == "pager" && body["base"] as? String == "main" && body["draft"] as? Bool == true)
        #expect(body["body"] == nil)
    }

    @Test func refusedCreationCarriesTheReason() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls": .init(status: 422, body: #"{"message": "Validation Failed"}"#)])
        let new = NewPullRequest(title: "x", head: "a", base: "b", body: nil, draft: false)
        await #expect(throws: GitHubError.http(status: 422, message: "Validation Failed")) {
            try await GitHubClient(token: "t", transport: transport).createPullRequest(new, in: "octo/revue")
        }
    }

    @Test func commentsOnTheConversationAndCarriesARefusal() async throws {
        let comment = #"{"id": 5, "user": {"login": "octo"}, "body": "Looks good", "created_at": "2026-12-01T13:00:00Z", "html_url": "https://github.com/c/5"}"#
        let transport = StubTransport(sequences: ["/repos/octo/revue/issues/7/comments": [
            .init(status: 201, body: comment), .init(status: 403, body: #"{"message": "Resource not accessible by personal access token"}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        let created = try await client.comment(on: ref, body: "Looks good")
        #expect(created.id == 5 && created.body == "Looks good")
        #expect(transport.requests.last?.httpMethod == "POST")
        #expect(try sent(transport.requests.last)["body"] as? String == "Looks good")
        await #expect(throws: GitHubError.self) { try await client.comment(on: ref, body: "Again") }
    }

    @Test func closesAndReopensWithPatch() async throws {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7": .init(body: pullJSON)])
        let client = GitHubClient(token: "t", transport: transport)
        _ = try await client.setOpen(false, pullRequest: ref)
        #expect(transport.requests.last?.httpMethod == "PATCH")
        #expect(try sent(transport.requests.last)["state"] as? String == "closed")
        _ = try await client.setOpen(true, pullRequest: ref)
        #expect(try sent(transport.requests.last)["state"] as? String == "open")
    }

    @Test func draftAndReadyAreGraphQLMutationsOnTheNodeID() async throws {
        let transport = StubTransport(sequences: ["/graphql": [
            .init(body: #"{"data": {"change": {"pullRequest": {"isDraft": true}}}}"#),
            .init(body: #"{"data": {"change": {"pullRequest": {"isDraft": false}}}}"#),
            .init(body: #"{"data": {"change": null}}"#),
            .init(body: #"{"errors": [{"message": "Draft pull requests are not supported in this repository."}]}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        func body() -> String { transport.requests.last?.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? "" }

        #expect(try await client.setDraft(true, pullRequestID: "PR_7"))
        #expect(body().contains("convertPullRequestToDraft") && body().contains(#""id":"PR_7""#))
        #expect(try await client.setDraft(false, pullRequestID: "PR_7") == false)
        #expect(body().contains("markPullRequestReadyForReview"))
        await #expect(throws: GitHubError.invalidResponse) { try await client.setDraft(true, pullRequestID: "PR_7") }
        await #expect(throws: GitHubError.graphQL(message: "Draft pull requests are not supported in this repository.")) {
            try await client.setDraft(true, pullRequestID: "PR_7")
        }
    }

    @Test func mergesWithMethodAndHeadCommit() async throws {
        let transport = StubTransport(sequences: ["/repos/octo/revue/pulls/7/merge": [
            .init(body: #"{"merged": true, "message": "Pull Request successfully merged", "sha": "fff"}"#),
            .init(status: 405, body: #"{"message": "Pull Request is not mergeable"}"#),
            .init(status: 409, body: #"{"message": "Head branch was modified. Review and try the merge again."}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        try await client.merge(ref, method: .squash, sha: "abc")
        let body = try sent(transport.requests.first)
        #expect(transport.requests.first?.httpMethod == "PUT")
        #expect(body["merge_method"] as? String == "squash" && body["sha"] as? String == "abc")

        await #expect(throws: GitHubError.http(status: 405, message: "Pull Request is not mergeable")) {
            try await client.merge(ref, method: .merge, sha: "abc")
        }
        await #expect(throws: GitHubError.http(status: 409, message: "Head branch was modified. Review and try the merge again.")) {
            try await client.merge(ref, method: .merge, sha: "abc")
        }
    }

    @Test func mergeSettingsOfferOnlyAllowedMethods() async throws {
        let transport = StubTransport(sequences: ["/repos/octo/revue": [
            .init(body: #"{"allow_merge_commit": false, "allow_squash_merge": true, "allow_rebase_merge": false, "delete_branch_on_merge": true}"#),
            .init(body: #"{"id": 1}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        let settings = try await client.mergeSettings(of: "octo/revue")
        #expect(settings.methods == [.squash] && settings.deleteBranchOnMerge == true)
        // Without push access GitHub leaves the fields out; every method is offered then.
        #expect(try await client.mergeSettings(of: "octo/revue").methods == MergeMethod.allCases)
    }

    @Test func deletesBranchWithoutBodyAndAcceptsNoContent() async throws {
        let transport = StubTransport(sequences: ["/repos/octo/revue/git/refs/heads/feature/pager": [
            .init(status: 204, body: ""), .init(status: 422, body: #"{"message": "Reference does not exist"}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        try await client.deleteBranch("feature/pager", in: "octo/revue")
        #expect(transport.requests.first?.httpMethod == "DELETE" && transport.requests.first?.httpBody == nil)
        await #expect(throws: GitHubError.http(status: 422, message: "Reference does not exist")) {
            try await client.deleteBranch("feature/pager", in: "octo/revue")
        }
    }

    @Test func requestsAndTakesBackReviewers() async throws {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7/requested_reviewers": .init(status: 201, body: pullJSON),
            "/repos/octo/revue/assignees": .init(body: #"[{"login": "ann", "avatar_url": null}]"#)
        ])
        let client = GitHubClient(token: "t", transport: transport)
        #expect(try await client.reviewerCandidates(in: "octo/revue", page: 1).items.map(\.login) == ["ann"])

        try await client.setReviewRequested(true, logins: ["ann"], for: ref)
        #expect(transport.requests.last?.httpMethod == "POST")
        #expect(try sent(transport.requests.last)["reviewers"] as? [String] == ["ann"])
        try await client.setReviewRequested(false, logins: ["ann"], for: ref)
        #expect(transport.requests.last?.httpMethod == "DELETE")
        #expect(try sent(transport.requests.last)["reviewers"] as? [String] == ["ann"])
    }
}
