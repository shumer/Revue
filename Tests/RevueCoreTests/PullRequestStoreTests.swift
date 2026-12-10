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

    private func commit(_ sha: String, at time: String?) -> String {
        let date = time.map { "\"\($0)\"" } ?? "null"
        return #"{"sha": "\#(sha)", "commit": {"message": "Change \#(sha)", "author": {"name": "A", "date": \#(date)}}, "author": null, "html_url": "https://github.com/c/\#(sha)"}"#
    }

    private let checkRuns = """
        {"total_count": 2, "check_runs": [
          {"id": 1, "name": "build", "status": "completed", "conclusion": "success", "html_url": "https://github.com/octo/revue/runs/1", "app": {"name": "GitHub Actions"}},
          {"id": 2, "name": "lint", "status": "in_progress", "conclusion": null, "html_url": null, "app": null}]}
        """

    @Test func timelineMergesByDateAndDropsWhatIsNotConversation() async {
        let comments = #"[{"id": 1, "user": {"login": "a"}, "body": "Later", "created_at": "2026-12-01T13:00:00Z", "html_url": "https://github.com/c/1"}]"#
        let reviews = "[\(review(2, "APPROVED")), \(review(3, "COMMENTED")), \(review(4, "COMMENTED", body: "Summary", at: "2026-12-01T11:00:00Z")), \(review(5, "PENDING", at: nil)), \(review(6, "CHANGES_REQUESTED", at: "2026-12-01T14:00:00Z"))]"
        let commits = "[\(commit("a1", at: "2026-12-01T09:00:00Z")), \(commit("a2", at: "2026-12-01T09:30:00Z")), \(commit("a3", at: "2026-12-01T13:30:00Z")), \(commit("a0", at: nil))]"
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7": .init(body: pullJSON),
            "/repos/octo/revue/issues/7/comments": .init(body: comments),
            "/repos/octo/revue/pulls/7/reviews": .init(body: reviews),
            "/repos/octo/revue/pulls/7/commits": .init(body: commits),
            "/repos/octo/revue/commits/abc/check-runs": .init(body: checkRuns),
            "/repos/octo/revue/commits/abc/status": .init(body: #"{"state": "failure", "statuses": [{"id": 9, "context": "ci/legacy", "state": "error", "description": "Broken", "target_url": "https://ci.example.com/9"}]}"#)
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()

        #expect(store.pullRequest.value?.title == "Add pager")
        // Commits with nothing between them are one block, and a commit without a date goes first.
        #expect(store.timeline.value?.map(\.id) == ["commits-a0", "review-4", "review-2", "comment-1", "commits-a3", "review-6"])
        guard case .commits(let first) = store.timeline.value?.first else {
            Issue.record("Expected the first item to be a block of commits")
            return
        }
        #expect(first.map(\.sha) == ["a0", "a1", "a2"])
        #expect(store.commits.value?.count == 4)

        #expect(store.checks.value?.map(\.name) == ["build", "lint", "ci/legacy"])
        #expect(store.checks.value?.map(\.state) == [.success, .pending, .failure])
        #expect(store.checks.value?.last?.detail == "Broken" && store.checks.value?.first?.detail == "GitHub Actions")
        // Loading the commits tab after that asks GitHub for nothing.
        await store.loadCommits()
        #expect(transport.requests.filter { $0.url?.path.hasSuffix("/pulls/7/commits") == true }.count == 1)
    }

    @Test func checksFailOnTheirOwnAndAreSummedUpInOneLine() async {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7": .init(body: pullJSON),
            "/repos/octo/revue/issues/7/comments": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/reviews": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/commits": .init(body: "[]"),
            "/repos/octo/revue/commits/abc/check-runs": .init(status: 403, body: #"{"message": "Resource not accessible by personal access token"}"#),
            "/repos/octo/revue/commits/abc/status": .init(body: #"{"state": "pending", "statuses": []}"#)
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.checks.error as? GitHubError == .http(status: 403, message: "Resource not accessible by personal access token"))
        #expect(store.timeline.value?.isEmpty == true && store.pullRequest.value != nil)

        func check(_ state: CheckState) -> Check { Check(id: UUID().uuidString, name: "c", state: state) }
        #expect(CheckSummary([]) == nil)
        #expect(CheckSummary([check(.success)])?.text == "The check passed")
        #expect(CheckSummary([check(.success), check(.skipped), check(.neutral)])?.state == .success)
        #expect(CheckSummary([check(.success), check(.pending), check(.failure)])?.text == "1 of 3 checks failed")
        #expect(CheckSummary([check(.success), check(.pending), check(.cancelled)])?.text == "1 of 3 checks still running")
        #expect(CheckSummary([check(.success), check(.cancelled)])?.state == .cancelled)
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
        // Once with the failed timeline, once for the tab, and not again after that.
        #expect(transport.requests.filter { $0.url?.path.hasSuffix("/commits") == true }.count == 2)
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
