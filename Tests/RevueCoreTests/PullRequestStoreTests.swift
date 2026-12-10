import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct PullRequestStoreTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)
    private let pullJSON = """
        {"number": 7, "title": "Add pager", "state": "open", "draft": false, "user": {"login": "octo"}, "body": "Text",
         "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-02T10:00:00Z", "merged_at": null,
         "html_url": "https://github.com/octo/revue/pull/7", "labels": [],
         "head": {"ref": "pager", "sha": "abc"}, "base": {"ref": "main", "sha": "def"}}
        """

    private func review(_ id: Int, _ state: String, body: String = "", at time: String? = "2026-12-01T12:00:00Z") -> String {
        let submitted = time.map { "\"\($0)\"" } ?? "null"
        return #"{"id": \#(id), "user": {"login": "b"}, "body": "\#(body)", "state": "\#(state)", "submitted_at": \#(submitted), "html_url": "https://github.com/r/\#(id)"}"#
    }

    @Test func timelineMergesByDateAndDropsWhatIsNotConversation() async {
        let comments = #"[{"id": 1, "user": {"login": "a"}, "body": "Later", "created_at": "2026-12-01T13:00:00Z", "html_url": "https://github.com/c/1"}]"#
        let reviews = "[\(review(2, "APPROVED")), \(review(3, "COMMENTED")), \(review(4, "COMMENTED", body: "Summary", at: "2026-12-01T11:00:00Z")), \(review(5, "PENDING", at: nil)), \(review(6, "CHANGES_REQUESTED", at: "2026-12-01T14:00:00Z"))]"
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7": .init(body: pullJSON),
            "/repos/octo/revue/issues/7/comments": .init(body: comments),
            "/repos/octo/revue/pulls/7/reviews": .init(body: reviews)
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()

        #expect(store.pullRequest.value?.title == "Add pager")
        #expect(store.timeline.value?.map(\.kind) == [.reviewed, .approved, .comment, .changesRequested])
        #expect(store.timeline.value?.map(\.id) == ["review-4", "review-2", "comment-1", "review-6"])
    }

    @Test func failedPullRequestStopsBeforeTheTimeline() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7": .init(status: 404, body: #"{"message": "Not Found"}"#)])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()

        #expect(store.pullRequest.error as? GitHubError == .http(status: 404, message: "Not Found"))
        #expect(store.timeline.value == nil && transport.requests.count == 1)
    }

    @Test func timelineFailureKeepsThePullRequestAndCommitsLoadOnce() async {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7": .init(body: pullJSON),
            "/repos/octo/revue/issues/7/comments": .init(status: 500, body: #"{"message": "Server Error"}"#),
            "/repos/octo/revue/pulls/7/reviews": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/commits": .init(body: "[]")
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.pullRequest.value != nil)
        #expect(store.timeline.error != nil)

        await store.loadCommits()
        await store.loadCommits()
        #expect(store.commits.value?.isEmpty == true)
        #expect(transport.requests.filter { $0.url?.path.hasSuffix("/commits") == true }.count == 1)
    }

    @Test func queuesSearchAndRepositoryListsUseTheirEndpoints() async {
        let transport = StubTransport(replies: [
            "/search/issues": .init(body: #"{"total_count": 0, "items": []}"#),
            "/repos/octo/revue/pulls": .init(body: "[]")
        ])
        let client = GitHubClient(token: "t", transport: transport)
        let queue = PagedStore(query: PullRequestQuery.reviewRequested, client: client)
        await queue.reload()
        #expect(transport.requests.last?.url?.query(percentEncoded: false)?.contains("review-requested:@me") == true)
        #expect(queue.items.isEmpty && queue.state.value != nil)

        await queue.load(.authored)
        #expect(transport.requests.last?.url?.query(percentEncoded: false)?.contains("author:@me") == true)

        let list = PagedStore(query: PullRequestQuery.repository("octo/revue", .open), client: client)
        await list.load(.repository("octo/revue", .closed))
        #expect(transport.requests.last?.url?.path == "/repos/octo/revue/pulls")
        #expect(transport.requests.last?.url?.query()?.contains("state=closed") == true)
    }
}
