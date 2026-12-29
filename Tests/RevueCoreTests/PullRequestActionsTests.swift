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

    private func pullJSON(state: String = "open", merged: Bool = false, headRepo: String = "octo/revue", draft: Bool = false,
                          nodeID: String = "\"PR_7\"") -> String {
        """
        {"number": 7, "node_id": \(nodeID), "title": "Add pager", "state": "\(state)", "draft": \(draft), "user": {"login": "octo"}, "body": null,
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

    @Test func draftAndReadyAskGitHubAndReadThePullRequestAgain() async {
        let (store, _) = store([
            "/repos/octo/revue/pulls/7": [.init(body: pullJSON()), .init(body: pullJSON(draft: true))],
            // Every load also reads where Copilot stands; that read is not what this test is about.
            "/graphql": [.init(status: 500, body: "{}"),
                         .init(body: #"{"data": {"change": {"pullRequest": {"isDraft": true}}}}"#),
                         .init(status: 500, body: "{}"),
                         .init(body: #"{"errors": [{"message": "Not allowed"}]}"#)]
        ])
        await store.load()
        await store.setDraft(true)
        #expect(store.pullRequest.value?.status == .draft && store.sender.error == nil)

        await store.setDraft(false)
        #expect(store.sender.error as? GitHubError == .graphQL(message: "Not allowed"))
        #expect(store.pullRequest.value?.status == .draft)
    }

    @Test func withoutANodeIDNothingIsAskedAboutDrafts() async {
        let (store, transport) = store(["/repos/octo/revue/pulls/7": [.init(body: pullJSON(nodeID: "null"))]])
        await store.load()
        // The load itself asks where Copilot stands; the draft change must add nothing to that.
        let asked = transport.requests.count
        await store.setDraft(true)
        #expect(transport.requests.count == asked && store.sender.error == nil)
    }

    @Test func aCommentIsSentTrimmedShownAndARefusalKeepsTheReason() async {
        let comment = #"{"id": 5, "user": {"login": "octo"}, "body": "Looks good", "created_at": "2026-12-01T13:00:00Z", "html_url": "https://github.com/c/5"}"#
        // The same path takes the new comment and lists the conversation: sent, listed, refused.
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/issues/7/comments": [.init(status: 201, body: comment), .init(body: "[\(comment)]"),
                                                    .init(status: 403, body: #"{"message": "Forbidden"}"#)],
            "/repos/octo/revue/pulls/7/reviews": [empty],
            "/repos/octo/revue/pulls/7/commits": [empty],
            "/repos/octo/revue/issues/7/events": [empty]
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))

        // Nothing but spaces is not a comment, and nothing is asked of GitHub.
        #expect(await store.comment("  \n ") == false)
        #expect(transport.requests.isEmpty)

        #expect(await store.comment("  Looks good\n"))
        let sent = transport.requests.first { $0.httpMethod == "POST" }?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
        #expect(sent == ["body": "Looks good"])
        #expect(store.timeline.value?.map(\.id) == ["comment-5"])

        #expect(await store.comment("Again") == false)
        #expect(store.sender.error as? GitHubError == .http(status: 403, message: "Forbidden"))
        // What was on screen stays.
        #expect(store.timeline.value?.map(\.id) == ["comment-5"])
    }

    @Test func anOwnCommentIsChangedAndDeletedAndARefusalLeavesItThere() async {
        func comment(_ body: String) -> String {
            #"[{"id": 5, "user": {"login": "octo"}, "body": "\#(body)", "created_at": "2026-12-01T13:00:00Z", "html_url": "https://github.com/c/5"}]"#
        }
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/issues/7/comments": [.init(body: comment("Old")), .init(body: comment("New")), empty],
            "/repos/octo/revue/issues/comments/5": [.init(status: 403, body: #"{"message": "Forbidden"}"#), .init(body: "{}"), .init(status: 204, body: "")],
            "/repos/octo/revue/pulls/7/reviews": [empty],
            "/repos/octo/revue/pulls/7/commits": [empty],
            "/repos/octo/revue/issues/7/events": [empty]
        ])
        let store = PullRequestStore(ref: ref, viewer: "Octo", client: GitHubClient(token: "t", transport: transport))
        var bodies: [String] {
            (store.timeline.value ?? []).compactMap { if case .entry(let entry) = $0 { entry.body } else { nil } }
        }
        await store.loadTimeline()
        guard case .entry(let entry)? = store.timeline.value?.first, let id = entry.commentID else { Issue.record("No comment"); return }
        #expect(id == .conversation(5) && entry.reviewID == nil)
        #expect(store.isOwn(entry.author) && !store.isOwn(Owner(login: "ann")) && !store.isOwn(nil))
        #expect(!PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport)).isOwn(entry.author))

        let asked = transport.requests.count
        #expect(await store.edit(id, text: " \n") == false)
        #expect(transport.requests.count == asked)

        #expect(await store.edit(id, text: "New") == false)
        #expect(store.sender.error as? GitHubError == .http(status: 403, message: "Forbidden"))
        #expect(bodies == ["Old"])

        #expect(await store.edit(id, text: " New\n"))
        #expect(bodies == ["New"])
        await store.delete(id)
        #expect(bodies.isEmpty && store.sender.error == nil)
    }

    @Test func theDescriptionIsReplacedAndARefusalKeepsTheOldOne() async {
        let (store, transport) = store(["/repos/octo/revue/pulls/7": [
            .init(status: 422, body: #"{"message": "Validation Failed"}"#), .init(body: pullJSON())
        ]])
        #expect(await store.editDescription("  ") == false)
        #expect(transport.requests.isEmpty)
        #expect(await store.editDescription("Better") == false)
        #expect(store.pullRequest.value == nil && store.sender.error != nil)

        #expect(await store.editDescription(" Better\n"))
        #expect(store.pullRequest.value?.number == 7)
        #expect(transport.requests.last?.httpMethod == "PATCH")
        #expect(transport.requests.last?.httpBody.map { String(decoding: $0, as: UTF8.self) } == #"{"body":"Better"}"#)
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

    private func repoJSON(_ id: Int, _ fullName: String, fork: Bool = false, parent: String? = nil, branch: String = "main") -> String {
        let name = fullName.split(separator: "/").last.map(String.init) ?? ""
        let owner = fullName.split(separator: "/").first.map(String.init) ?? ""
        return """
        {"id": \(id), "name": "\(name)", "full_name": "\(fullName)", "owner": {"login": "\(owner)"}, "private": false,
         "default_branch": "\(branch)", "fork": \(fork), "archived": false, "html_url": "https://github.com/\(fullName)"\(parent.map { ", \"parent\": \($0)" } ?? "")}
        """
    }

    private let branches = StubTransport.Reply(body: #"[{"name": "main", "commit": {"sha": "1"}}, {"name": "pager", "commit": {"sha": "2"}}]"#)

    @Test func newPullRequestRules() {
        #expect(PullRequestRules.createProblem(title: "T", head: nil, base: "main", sameRepository: true) != nil)
        #expect(PullRequestRules.createProblem(title: "T", head: "main", base: "main", sameRepository: true) != nil)
        #expect(PullRequestRules.createProblem(title: "T", head: "main", base: "main", sameRepository: false) == nil)
        #expect(PullRequestRules.createProblem(title: "  ", head: "a", base: "main", sameRepository: true) != nil)
        #expect(PullRequestRules.createProblem(title: "T", head: "a", base: "main", sameRepository: true) == nil)
    }

    @Test func insideOneRepositoryNothingChanges() async throws {
        let transport = StubTransport(sequences: [
            "/repos/octo/revue": [.init(body: repoJSON(1, "octo/revue"))],
            "/repos/octo/revue/branches": [branches],
            "/repos/octo/revue/pulls": [.init(status: 422, body: #"{"message": "No commits between main and pager"}"#), .init(status: 201, body: pullJSON())]
        ])
        let store = NewPullRequestStore(repository: repository, viewer: "octo", client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.repositories.value?.map(\.fullName) == ["octo/revue"])
        #expect(store.sourceBranches.value == ["main", "pager"] && store.base == "main" && store.head == nil)

        #expect(await store.create() == nil)
        #expect(!transport.requests.contains { $0.httpMethod == "POST" })

        store.head = "pager"
        store.title = " Add pager "
        store.body = "  \n"
        #expect(await store.create() == nil)
        #expect(store.sender.error as? GitHubError == .http(status: 422, message: "No commits between main and pager"))

        #expect(await store.create() == PullRequestRef(repository: "octo/revue", number: 7))
        let body = try #require(transport.requests.last?.httpBody)
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["title"] as? String == "Add pager" && sent["head"] as? String == "pager" && sent["body"] == nil)
    }

    @Test func fromAForkOnScreenThePullRequestGoesToTheOriginal() async throws {
        let fork = Repository(id: 2, name: "revue", fullName: "me/revue", owner: Owner(login: "me"), fork: true,
                              htmlUrl: URL(string: "https://github.com/me/revue")!)
        let transport = StubTransport(sequences: [
            "/repos/me/revue": [.init(body: repoJSON(2, "me/revue", fork: true, parent: repoJSON(1, "octo/revue", branch: "develop")))],
            "/repos/me/revue/branches": [branches],
            "/repos/octo/revue/branches": [.init(body: #"[{"name": "develop", "commit": {"sha": "1"}}]"#)],
            "/repos/octo/revue/pulls": [.init(status: 201, body: pullJSON())]
        ])
        let store = NewPullRequestStore(repository: fork, viewer: "me", client: GitHubClient(token: "t", transport: transport))
        await store.load()

        #expect(store.repositories.value?.map(\.fullName) == ["octo/revue", "me/revue"])
        #expect(store.source.fullName == "me/revue" && store.target.fullName == "octo/revue")
        #expect(store.base == "develop" && store.targetBranches.value == ["develop"])

        store.head = "main"
        store.title = "Sync"
        #expect(await store.create() == PullRequestRef(repository: "octo/revue", number: 7))
        let request = try #require(transport.requests.last)
        #expect(request.url?.path == "/repos/octo/revue/pulls")
        let data = try #require(request.httpBody)
        let sent = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(sent["head"] as? String == "me:main" && sent["base"] as? String == "develop")
    }

    @Test func fromTheOriginalTheViewersForkIsOfferedAndCanBeSwapped() async {
        let transport = StubTransport(sequences: [
            "/repos/octo/revue": [.init(body: repoJSON(1, "octo/revue"))],
            "/repos/me/revue": [.init(body: repoJSON(2, "me/revue", fork: true, parent: repoJSON(1, "octo/revue")))],
            "/repos/me/revue/branches": [branches],
            "/repos/octo/revue/branches": [branches]
        ])
        let store = NewPullRequestStore(repository: repository, viewer: "me", client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.repositories.value?.map(\.fullName) == ["octo/revue", "me/revue"])
        #expect(store.source.fullName == "me/revue" && store.target.fullName == "octo/revue")

        store.head = "pager"
        await store.select(source: repository)
        #expect(store.source.fullName == "octo/revue" && store.head == nil)
        store.head = "main"
        store.title = "T"
        #expect(store.problem != nil)
    }

    @Test func aRepositoryWithTheSameNameThatIsNotAForkIsIgnored() async {
        let transport = StubTransport(sequences: [
            "/repos/octo/revue": [.init(body: repoJSON(1, "octo/revue"))],
            "/repos/me/revue": [.init(body: repoJSON(9, "me/revue"))],
            "/repos/octo/revue/branches": [branches]
        ])
        let store = NewPullRequestStore(repository: repository, viewer: "me", client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.repositories.value?.map(\.fullName) == ["octo/revue"])

        let missing = StubTransport(sequences: ["/repos/octo/revue": [.init(status: 404, body: #"{"message": "Not Found"}"#)]])
        let failed = NewPullRequestStore(repository: repository, viewer: "me", client: GitHubClient(token: "t", transport: missing))
        await failed.load()
        #expect(failed.repositories.error != nil && failed.sourceBranches.value == nil)
    }
}
