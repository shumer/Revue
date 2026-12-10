import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct PullRequestsTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)

    private func pullJSON(state: String = "open", draft: Bool = false, mergedAt: String = "null", extra: String = "") -> String {
        """
        {"number": 7, "title": "Add pager", "state": "\(state)", "draft": \(draft), "user": {"login": "octo"}, "body": null,
         "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-02T10:00:00Z", "merged_at": \(mergedAt),
         "html_url": "https://github.com/octo/revue/pull/7", "labels": [{"name": "bug", "color": "d73a4a"}],
         "head": {"ref": "pager", "sha": "abc", "label": "octo:pager"}, "base": {"ref": "main", "sha": "def", "label": "octo:main"}\(extra)}
        """
    }

    @Test func listsPullRequestsOfARepositoryWithStatus() async throws {
        let body = "[\(pullJSON()), \(pullJSON(draft: true)), \(pullJSON(state: "closed")), \(pullJSON(state: "closed", mergedAt: "\"2026-12-03T10:00:00Z\""))]"
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls": .init(body: body)])
        let page = try await GitHubClient(token: "t", transport: transport).pullRequests(in: "octo/revue", filter: .all, page: 2)

        #expect(page.items.map(\.status) == [.open, .draft, .closed, .merged])
        #expect(page.items.first?.ref == ref)
        #expect(page.items.first?.labels.map(\.name) == ["bug"])
        let query = try #require(transport.requests.first?.url?.query())
        #expect(query.contains("state=all") && query.contains("sort=updated") && query.contains("page=2"))
    }

    @Test func searchAddsQualifierAndReadsRepositoryFromURL() async throws {
        let body = """
        {"total_count": 61, "items": [{"number": 12, "title": "Fix", "state": "closed", "user": null, "labels": [],
          "updated_at": "2026-12-02T10:00:00Z", "repository_url": "https://api.github.com/repos/acme/site",
          "pull_request": {"merged_at": "2026-12-02T09:00:00Z"}}]}
        """
        let transport = StubTransport(replies: ["/search/issues": .init(body: body)])
        let page = try await GitHubClient(token: "t", transport: transport).searchPullRequests("is:open author:@me", page: 1)

        #expect(page.items.first?.ref == PullRequestRef(repository: "acme/site", number: 12))
        #expect(page.items.first?.status == .merged)
        #expect(page.items.first?.author == nil)
        #expect(page.pageCount == 3)
        let query = try #require(transport.requests.first?.url?.query(percentEncoded: false))
        #expect(query.contains("q=is:pr is:open author:@me"))
    }

    @Test func loadsOnePullRequestWithMergeability() async throws {
        let extra = #", "commits": 3, "additions": 10, "deletions": 2, "changed_files": 4, "mergeable": null, "mergeable_state": "unknown""#
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7": .init(body: pullJSON(extra: extra))])
        let pullRequest = try await GitHubClient(token: "t", transport: transport).pullRequest(ref)

        #expect(pullRequest.mergeable == nil && pullRequest.changedFiles == 4)
        #expect(pullRequest.head.label == "octo:pager" && pullRequest.body == nil)
    }

    @Test func missingPullRequestIsAnError() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7": .init(status: 404, body: #"{"message": "Not Found"}"#)])
        await #expect(throws: GitHubError.http(status: 404, message: "Not Found")) {
            try await GitHubClient(token: "t", transport: transport).pullRequest(ref)
        }
    }

    @Test func undecodableListIsAnErrorNotAnEmptyList() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls": .init(body: #"[{"number": "seven"}]"#)])
        await #expect(throws: (any Error).self) {
            try await GitHubClient(token: "t", transport: transport).pullRequests(in: "octo/revue", filter: .open, page: 1)
        }
    }

    @Test func loadsCommentsReviewsAndCommits() async throws {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/issues/7/comments": .init(body: #"[{"id": 1, "user": {"login": "a"}, "body": "Hi", "created_at": "2026-12-01T10:00:00Z", "html_url": "https://github.com/c/1"}]"#),
            "/repos/octo/revue/pulls/7/reviews": .init(body: #"[{"id": 2, "user": {"login": "b"}, "body": "", "state": "PENDING", "html_url": "https://github.com/r/2"}]"#),
            "/repos/octo/revue/pulls/7/commits": .init(body: "[]")
        ])
        let client = GitHubClient(token: "t", transport: transport)

        #expect(try await client.issueComments(of: ref, page: 1).items.first?.body == "Hi")
        #expect(try await client.reviews(of: ref, page: 1).items.first?.submittedAt == nil)
        #expect(try await client.commits(of: ref, page: 1).items.isEmpty)
    }
}
