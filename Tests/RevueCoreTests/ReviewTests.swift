import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct ReviewTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)
    private let filesJSON = #"[{"filename": "a.swift", "status": "modified", "additions": 2, "deletions": 1, "patch": "@@ -10,3 +10,4 @@ func a()\n keep\n-old\n+new\n+more\n last\n\\ No newline at end of file"}]"#

    private func threadsJSON(_ nodes: String, next: String? = nil) -> String {
        let cursor = next.map { "\"\($0)\"" } ?? "null"
        return #"{"data": {"repository": {"pullRequest": {"reviewThreads": {"pageInfo": {"hasNextPage": \#(next != nil), "endCursor": \#(cursor)}, "nodes": [\#(nodes)]}}}}}"#
    }

    private func thread(_ id: String, line: String, side: String = "RIGHT", resolved: Bool = false, review: String = "") -> String {
        #"{"id": "\#(id)", "isResolved": \#(resolved), "isOutdated": false, "path": "a.swift", "line": \#(line), "diffSide": "\#(side)", "viewerCanResolve": true, "viewerCanUnresolve": true, "comments": {"nodes": [{"databaseId": 11, "body": "Why?", "createdAt": "2026-12-01T10:00:00Z", "url": "https://github.com/c/\#(id)", "author": {"login": "a"}\#(review)}]}}"#
    }

    @Test func threadsAreFoundByTheReviewThatStartedThem() async {
        let nodes = [
            thread("T1", line: "11", review: #", "pullRequestReview": {"databaseId": 5}, "diffHunk": "@@ -1,2 +1,3 @@\n a\n+b""#),
            thread("T2", line: "12", resolved: true, review: #", "pullRequestReview": {"databaseId": 5}"#),
            thread("T3", line: "13", review: #", "pullRequestReview": {"databaseId": 6}"#),
            // A comment GitHub ties to no review, and one whose review has no number.
            thread("T4", line: "14"),
            thread("T5", line: "15", resolved: true, review: #", "pullRequestReview": {"databaseId": null}"#)
        ].joined(separator: ", ")
        let transport = StubTransport(replies: ["/graphql": .init(body: threadsJSON(nodes))])
        let store = ReviewStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        #expect(store.reviewsWithThreads.isEmpty && store.openThreads.isEmpty && store.threads(startedBy: 5).isEmpty)

        await store.loadThreads()
        #expect(store.threads(startedBy: 5).map(\.id) == ["T1", "T2"] && store.threads(startedBy: 7).isEmpty)
        #expect(store.reviewsWithThreads == [5, 6])
        #expect(store.openThreads.map(\.id) == ["T1", "T3", "T4"])
        #expect(store.threads(startedBy: 5).first?.replies.first?.diffHunk == "@@ -1,2 +1,3 @@\n a\n+b")
        let sent = transport.requests.first?.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        #expect(sent.contains("pullRequestReview { databaseId }") && sent.contains("diffHunk"))
    }

    @Test func aCommentOnALineIsChangedAndDeletedAndTheThreadsAreReadAgain() async {
        let transport = StubTransport(sequences: [
            "/graphql": [.init(body: threadsJSON(thread("T1", line: "11"))), .init(body: threadsJSON(thread("T1", line: "11"))), .init(body: threadsJSON(""))],
            "/repos/octo/revue/pulls/comments/11": [.init(status: 404, body: #"{"message": "Not Found"}"#), .init(body: "{}"), .init(status: 204, body: "")]
        ])
        let store = ReviewStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.loadThreads()
        guard let id = store.threads.value?.first?.replies.first?.commentID else { Issue.record("No comment"); return }
        #expect(id == .line(11))
        #expect(await store.edit(id, text: "") == false && transport.requests.count == 1)
        #expect(await store.edit(id, text: "Because") == false && store.actionError != nil)
        // Refused, so nothing is read again.
        #expect(transport.requests.count == 2)
        #expect(await store.edit(id, text: "Because") && transport.requests.count == 4)
        await store.delete(id)
        #expect(store.threads.value?.isEmpty == true)
    }

    @Test func theTailOfAHunkIsItsLastLinesWithoutTheHeader() {
        let hunk = "@@ -10,4 +10,5 @@ func a()\n one\n two\n-three\n+four\n+five"
        #expect(DiffParser.tail(ofHunk: hunk).map(\.text) == ["two", "three", "four", "five"])
        #expect(DiffParser.tail(ofHunk: hunk).map(\.kind) == [.context, .deletion, .addition, .addition])
        #expect(DiffParser.tail(ofHunk: hunk).last?.newNumber == 13)
        #expect(DiffParser.tail(ofHunk: hunk, lines: 9).count == 5)
        #expect(DiffParser.tail(ofHunk: "@@ -1 +1 @@").isEmpty && DiffParser.tail(ofHunk: "").isEmpty)
    }

    @Test func parsesNumbersOnBothSidesAndSkipsNoNewlineMarker() {
        #expect(DiffParser.parse("@@ -1 +1,3 @@\n+    a b\n+\t\t c\n+x").map(\.indentation) == [0, 4, 3, 0])
        #expect(DiffLine.indentation(of: "  \tx y") == 3)
        #expect(DiffLine.indentation(of: "") == 0)
        let lines = DiffParser.parse("@@ -10,3 +10,4 @@ func a()\n keep\n-old\n+new\n+more\n last\n\\ No newline at end of file\n@@ -40 +41,2 @@\n-x\n+y\n+")
        #expect(lines.map(\.kind) == [.hunk, .context, .deletion, .addition, .addition, .context, .hunk, .deletion, .addition, .addition])
        #expect(lines.map(\.oldNumber) == [nil, 10, 11, nil, nil, 12, nil, 40, nil, nil])
        #expect(lines.map(\.newNumber) == [nil, 10, nil, 11, 12, 13, nil, nil, 41, 42])
        #expect(lines[2].anchor == DiffAnchor(line: 11, side: .left))
        #expect(lines[3].anchor == DiffAnchor(line: 11, side: .right))
        #expect(lines[0].anchor == nil && lines[1].text == "keep" && lines[9].text == "")
    }

    @Test func emptyAndForeignTextGiveNoLines() {
        #expect(DiffParser.parse("").isEmpty)
        #expect(DiffParser.parse("Binary files differ\n+not in a hunk").isEmpty)
    }

    @Test func rulesMatchWhatGitHubAccepts() {
        #expect(ReviewRules.problem(event: .approve, body: "", pendingCount: 0) == nil)
        #expect(ReviewRules.problem(event: .requestChanges, body: "  \n", pendingCount: 3) != nil)
        #expect(ReviewRules.problem(event: .requestChanges, body: "Fix it", pendingCount: 0) == nil)
        #expect(ReviewRules.problem(event: .comment, body: "", pendingCount: 0) != nil)
        #expect(ReviewRules.problem(event: .comment, body: "", pendingCount: 1) == nil)
    }

    @Test func loadsFilesAndPlacesThreadsOnLinesOrBelow() async {
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/pulls/7/files": [.init(body: filesJSON)],
            "/graphql": [.init(body: threadsJSON(thread("T1", line: "11", side: "LEFT"), next: "c1")),
                         .init(body: threadsJSON("\(thread("T2", line: "99")), \(thread("T3", line: "null", resolved: true))"))]
        ])
        let store = ReviewStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()

        let file = try? #require(store.files.value?.first)
        #expect(file?.lines.count == 6 && store.filesTruncated == false)
        #expect(store.threads(at: DiffAnchor(line: 11, side: .left), in: "a.swift").map(\.id) == ["T1"])
        #expect(store.threads(at: DiffAnchor(line: 11, side: .right), in: "a.swift").isEmpty)
        #expect(file.map { store.detachedThreads(in: $0).map(\.id) } == ["T2", "T3"])
        #expect(store.threadCount(in: "a.swift") == 2)
    }

    @Test func filesAndThreadsFailIndependently() async {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7/files": .init(body: filesJSON),
            "/graphql": .init(body: #"{"errors": [{"message": "Forbidden"}]}"#)
        ])
        let store = ReviewStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.files.value?.count == 1)
        #expect(store.threads.error as? GitHubError == .graphQL(message: "Forbidden"))
    }

    @Test func pendingCommentsAreSentOnceAndKeptWhenRefused() async throws {
        let accepted = #"{"id": 5, "user": null, "body": "", "state": "COMMENTED", "submitted_at": "2026-12-01T10:00:00Z", "html_url": "https://github.com/r/5"}"#
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/pulls/7/reviews": [.init(status: 422, body: #"{"message": "Line must be part of the diff"}"#), .init(body: accepted)],
            "/graphql": [.init(body: threadsJSON(""))]
        ])
        let store = ReviewStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        let anchor = DiffAnchor(line: 11, side: .right)
        store.addPending("   ", at: anchor, in: "a.swift")
        store.addPending(" Typo \n", at: anchor, in: "a.swift")
        store.addPending("Remove me", at: anchor, in: "a.swift")
        store.removePending(try #require(store.pending.last?.id))
        #expect(store.pending(at: anchor, in: "a.swift").map(\.body) == ["Typo"])

        #expect(await store.submit(event: .requestChanges, body: "", commitID: "abc") == false)
        #expect(transport.requests.isEmpty)

        #expect(await store.submit(event: .comment, body: "", commitID: "abc") == false)
        #expect(store.actionError as? GitHubError == .http(status: 422, message: "Line must be part of the diff"))
        #expect(store.pending.count == 1 && store.isSending == false)

        #expect(await store.submit(event: .comment, body: "", commitID: "abc"))
        #expect(store.pending.isEmpty && store.threads.value != nil)
    }

    @Test func replyAndResolveReloadThreads() async throws {
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/pulls/7/comments/11/replies": [.init(status: 201, body: #"{"id": 12}"#)],
            "/graphql": [.init(body: threadsJSON(thread("T1", line: "11"))),
                         .init(body: threadsJSON(thread("T1", line: "11"))),
                         .init(body: #"{"data": {"change": {"thread": {"isResolved": true}}}}"#),
                         .init(body: threadsJSON(thread("T1", line: "11", resolved: true)))]
        ])
        let store = ReviewStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.loadThreads()
        let thread = try #require(store.threads.value?.first)

        #expect(await store.reply("  ", to: thread) == false)
        #expect(await store.reply("Done", to: thread))
        await store.setResolved(true, thread: thread)
        #expect(store.threads.value?.first?.isResolved == true)
        #expect(store.actionError == nil)
    }
}
