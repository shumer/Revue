import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct PullRequestActionsStoreTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)
    private let repository = Repository(id: 1, name: "revue", fullName: "octo/revue", owner: Owner(login: "octo"),
                                        htmlUrl: URL(string: "https://github.com/octo/revue")!)

    private func pullJSON(state: String = "open", merged: Bool = false, headRepo: String = "octo/revue") -> String {
        """
        {"number": 7, "title": "Add pager", "state": "\(state)", "draft": false, "user": {"login": "octo"}, "body": null,
         "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-02T10:00:00Z", "merged_at": \(merged ? "\"2026-12-03T10:00:00Z\"" : "null"),
         "html_url": "https://github.com/octo/revue/pull/7", "labels": [], "requested_reviewers": [],
         "head": {"ref": "pager", "sha": "abc", "repo": {"full_name": "\(headRepo)"}}, "base": {"ref": "main", "sha": "def"}}
        """
    }

    private let empty = StubTransport.Reply(body: "[]")

    private func store(_ sequences: [String: [StubTransport.Reply]]) -> (PullRequestStore, StubTransport) {
        var all = sequences
        all["/repos/octo/revue/issues/7/comments"] = [empty]
        all["/repos/octo/revue/pulls/7/reviews"] = [empty]
        let transport = StubTransport(sequences: all)
        return (PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport)), transport)
    }

    @Test func closeAndReopenUpdateThePullRequest() async {
        let (store, transport) = store(["/repos/octo/revue/pulls/7": [
            .init(body: pullJSON()), .init(body: pullJSON(state: "closed")), .init(body: pullJSON(state: "closed")),
            .init(status: 422, body: #"{"message": "Cannot reopen"}"#)
        ]])
        await store.load()
        await store.setOpen(false)
        #expect(store.pullRequest.value?.status == .closed)
        #expect(transport.requests.contains { $0.httpMethod == "PATCH" })

        await store.setOpen(true)
        #expect(store.sender.error as? GitHubError == .http(status: 422, message: "Cannot reopen"))
        #expect(store.pullRequest.value?.status == .closed && store.sender.isSending == false)
    }

    @Test func mergeSendsTheCommitOnScreenAndReportsRefusal() async throws {
        let (store, transport) = store([
            "/repos/octo/revue/pulls/7": [.init(body: pullJSON()), .init(body: pullJSON(state: "closed", merged: true))],
            "/repos/octo/revue/pulls/7/merge": [.init(status: 405, body: #"{"message": "Not mergeable"}"#), .init(body: #"{"merged": true}"#)]
        ])
        #expect(await store.merge(method: .merge) == false)
        #expect(transport.requests.isEmpty)

        await store.load()
        #expect(await store.merge(method: .merge) == false)
        #expect(store.sender.error as? GitHubError == .http(status: 405, message: "Not mergeable"))
        #expect(store.deletableBranch == nil)

        #expect(await store.merge(method: .rebase))
        #expect(store.sender.error == nil && store.pullRequest.value?.status == .merged)
        let body = try #require(transport.requests.last { $0.httpMethod == "PUT" }?.httpBody)
        #expect(String(decoding: body, as: UTF8.self).contains(#""sha":"abc""#))
        #expect(store.deletableBranch == "pager")
    }

    @Test func branchIsDeletedOnceAndNeverInAFork() async {
        let (store, transport) = store([
            "/repos/octo/revue/pulls/7": [.init(body: pullJSON(state: "closed", merged: true))],
            "/repos/octo/revue/git/refs/heads/pager": [.init(status: 204, body: "")]
        ])
        await store.load()
        await store.deleteBranch()
        #expect(store.branchDeleted && store.deletableBranch == nil)
        await store.deleteBranch()
        #expect(transport.requests.filter { $0.httpMethod == "DELETE" }.count == 1)

        let (fork, _) = self.store(["/repos/octo/revue/pulls/7": [.init(body: pullJSON(state: "closed", merged: true, headRepo: "someone/revue"))]])
        await fork.load()
        #expect(fork.deletableBranch == nil)
    }

    @Test func branchIsNotOfferedWhenGitHubDeletesItItself() async {
        let (store, _) = store([
            "/repos/octo/revue/pulls/7": [.init(body: pullJSON(state: "closed", merged: true))],
            "/repos/octo/revue": [.init(body: #"{"delete_branch_on_merge": true}"#)]
        ])
        await store.load()
        await store.loadMergeSettings()
        #expect(store.deletableBranch == nil)
    }

    @Test func reviewersAreRequestedByTrimmedLogin() async throws {
        let (store, transport) = store([
            "/repos/octo/revue/pulls/7": [.init(body: pullJSON())],
            "/repos/octo/revue/pulls/7/requested_reviewers": [.init(status: 201, body: "{}")],
            "/repos/octo/revue/assignees": [.init(status: 403, body: #"{"message": "Forbidden"}"#)]
        ])
        await store.setReviewRequested(true, login: "   ")
        #expect(transport.requests.isEmpty)
        await store.setReviewRequested(true, login: " ann ")
        let body = try #require(transport.requests.first { $0.httpMethod == "POST" }?.httpBody)
        #expect(String(decoding: body, as: UTF8.self) == #"{"reviewers":["ann"]}"#)

        await store.loadReviewerCandidates()
        #expect(store.reviewerCandidates.error != nil)
    }

    @Test func newPullRequestRules() {
        #expect(PullRequestRules.createProblem(title: "T", head: nil, base: "main") != nil)
        #expect(PullRequestRules.createProblem(title: "T", head: "main", base: "main") != nil)
        #expect(PullRequestRules.createProblem(title: "  ", head: "a", base: "main") != nil)
        #expect(PullRequestRules.createProblem(title: "T", head: "a", base: "main") == nil)
    }

    @Test func newPullRequestIsCreatedOnlyWhenValid() async throws {
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/branches": [.init(body: #"[{"name": "main", "commit": {"sha": "1"}}, {"name": "pager", "commit": {"sha": "2"}}]"#)],
            "/repos/octo/revue/pulls": [.init(status: 422, body: #"{"message": "No commits between main and pager"}"#), .init(status: 201, body: pullJSON())]
        ])
        let store = NewPullRequestStore(repository: repository, client: GitHubClient(token: "t", transport: transport))
        await store.loadBranches()
        #expect(store.branches.value == ["main", "pager"] && store.base == "main")

        #expect(await store.create() == nil)
        #expect(transport.requests.count == 1)

        store.head = "pager"
        store.title = " Add pager "
        store.body = "  \n"
        #expect(await store.create() == nil)
        #expect(store.sender.error as? GitHubError == .http(status: 422, message: "No commits between main and pager"))

        #expect(await store.create() == PullRequestRef(repository: "octo/revue", number: 7))
        let body = try #require(transport.requests.last?.httpBody)
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["title"] as? String == "Add pager" && sent["body"] == nil && sent["draft"] as? Bool == false)
    }
}
