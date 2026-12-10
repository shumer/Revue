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

    private func signalNode(_ id: String, decision: String, rollup: String, verdicts: [String] = [], talk: String = "") -> String {
        let reviews = verdicts.map { #"{"state": "\#($0)"}"# }.joined(separator: ", ")
        return """
        {"id": "\(id)", "reviewDecision": \(decision), "commits": {"nodes": [{"commit": {"statusCheckRollup": \(rollup)}}]},
         "latestOpinionatedReviews": {"nodes": [\(reviews)]}\(talk)}
        """
    }

    @Test func readsChecksAndReviewOfManyPullRequestsAtOnce() async throws {
        let nodes = [
            signalNode("A", decision: #""APPROVED""#, rollup: #"{"state": "SUCCESS"}"#,
                       talk: #", "totalCommentsCount": 7, "reviewThreads": {"nodes": [{"isResolved": true}, {"isResolved": false}, {"isResolved": false}]}"#),
            signalNode("B", decision: #""REVIEW_REQUIRED""#, rollup: #"{"state": "ERROR"}"#, verdicts: ["CHANGES_REQUESTED", "APPROVED"]),
            signalNode("C", decision: "null", rollup: #"{"state": "EXPECTED"}"#, verdicts: ["APPROVED"]),
            signalNode("D", decision: #""REVIEW_REQUIRED""#, rollup: "null"),
            signalNode("E", decision: "null", rollup: "null"),
            // A node the token cannot see, and one that is not a pull request.
            "null", "{}"
        ].joined(separator: ", ")
        let transport = StubTransport(replies: ["/graphql": .init(body: #"{"data": {"nodes": [\#(nodes)]}}"#)])
        let signals = try await GitHubClient(token: "t", transport: transport).signals(ofPullRequests: ["A", "B", "C", "D", "E", "F", "G"])

        #expect(signals["A"] == PullRequestSignals(checks: .success, review: .approved, comments: 7, openThreads: 2))
        // Counts GitHub leaves out are zero, not an error.
        #expect(signals["B"]?.comments == 0 && signals["B"]?.openThreads == 0)
        let sent = try #require(transport.requests.first?.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        #expect(sent.contains("totalCommentsCount") && sent.contains("reviewThreads(first: 100)"))
        #expect(signals["B"] == PullRequestSignals(checks: .failure, review: .changesRequested))
        #expect(signals["C"] == PullRequestSignals(checks: .pending, review: .approved))
        #expect(signals["D"] == PullRequestSignals(checks: nil, review: .reviewRequired))
        #expect(signals["E"] == PullRequestSignals(checks: nil, review: nil))
        #expect(signals.count == 5)
        let body = try #require(transport.requests.first?.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        #expect(body.contains(#""ids":["A","B","C","D","E","F","G"]"#))
    }

    @Test func signalsOfNothingAskNothingAndAFailureIsAnError() async throws {
        let transport = StubTransport(replies: ["/graphql": .init(body: #"{"errors": [{"message": "Forbidden"}]}"#)])
        let client = GitHubClient(token: "t", transport: transport)

        #expect(try await client.signals(ofPullRequests: []).isEmpty)
        #expect(transport.requests.isEmpty)
        await #expect(throws: GitHubError.graphQL(message: "Forbidden")) { try await client.signals(ofPullRequests: ["A"]) }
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

        #expect(try await client.issueComments(of: ref).items.first?.body == "Hi")
        #expect(try await client.reviews(of: ref).items.first?.submittedAt == nil)
        #expect(try await client.commits(of: ref).items.isEmpty)
    }

    @Test func aLongListIsReadPageByPageUpToTheLimit() async throws {
        func comment(_ id: Int) -> String {
            #"[{"id": \#(id), "user": null, "body": "c", "created_at": "2026-12-01T10:00:00Z", "html_url": "https://github.com/c/\#(id)"}]"#
        }
        let next = #"<https://api.github.com/repos/octo/revue/issues/7/comments?per_page=100&page=2>; rel="next""#
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/issues/7/comments": [.init(headers: ["Link": next], body: comment(1)), .init(headers: ["Link": next], body: comment(2)), .init(body: comment(3))]
        ])
        let all = try await GitHubClient(token: "t", transport: transport).issueComments(of: ref)
        #expect(all.items.map(\.id) == [1, 2, 3] && !all.hasNext)
        #expect(transport.requests.compactMap { $0.url?.query() }.map { $0.contains("page=1") || $0.contains("page=2") || $0.contains("page=3") } == [true, true, true])
        #expect(transport.requests.last?.url?.query()?.contains("per_page=100&page=3") == true)

        // A list that never ends stops at the limit and says that there is more.
        let endless = StubTransport(replies: ["/repos/octo/revue/issues/7/comments": .init(headers: ["Link": next], body: comment(1))])
        let cut = try await GitHubClient(token: "t", transport: endless).issueComments(of: ref)
        #expect(cut.items.count == 5 && cut.hasNext && endless.requests.count == 5)

        // A page that fails fails the whole list: half a conversation is not shown as all of it.
        let broken = StubTransport(sequences: [
            "/repos/octo/revue/issues/7/comments": [.init(headers: ["Link": next], body: comment(1)), .init(status: 502, body: #"{"message": "Bad Gateway"}"#)]
        ])
        await #expect(throws: GitHubError.self) { try await GitHubClient(token: "t", transport: broken).issueComments(of: ref) }
    }

    @Test func readsEventsWithOnlyTheFieldsTheirKindCarries() async throws {
        let transport = StubTransport(replies: ["/repos/octo/revue/issues/7/events": .init(body: """
            [{"id": 1, "event": "labeled", "actor": {"login": "a"}, "created_at": "2026-12-01T10:00:00Z", "label": {"name": "bug", "color": "d73a4a"}},
             {"id": 2, "event": "review_requested", "actor": {"login": "a"}, "created_at": "2026-12-01T10:01:00Z", "requested_team": {"name": "core"}, "review_requester": {"login": "a"}},
             {"id": 3, "event": "renamed", "actor": null, "created_at": "2026-12-01T10:02:00Z", "rename": {"from": "Old", "to": "New"}},
             {"id": 4, "event": "something_new", "actor": {"login": "a"}, "created_at": "2026-12-01T10:03:00Z", "commit_id": null}]
            """)])
        let events = try await GitHubClient(token: "t", transport: transport).events(of: ref).items
        #expect(events.map(\.event) == ["labeled", "review_requested", "renamed", "something_new"])
        #expect(events[0].label?.name == "bug" && events[1].requestedTeam?.name == "core" && events[1].requestedReviewer == nil)
        #expect(events[2].rename == .init(from: "Old", to: "New") && events[2].actor == nil)
    }
}
