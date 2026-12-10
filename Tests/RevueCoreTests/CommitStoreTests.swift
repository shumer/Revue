import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct CommitStoreTests {
    private let ref = CommitRef(repository: "octo/revue", sha: "abc123")

    private func commitJSON(files: String?, message: String = "Add pager\\n\\nLong\\nbody\\n") -> String {
        """
        {"sha": "abc123", "html_url": "https://github.com/octo/revue/commit/abc123", "author": null,
         "commit": {"message": "\(message)", "author": {"name": "Octo", "date": "2026-12-01T10:00:00Z"}},
         "stats": {"additions": 2, "deletions": 1, "total": 3}, "parents": [{"sha": "p1"}, {"sha": "p2"}]\(files.map { ", \"files\": \($0)" } ?? "")}
        """
    }

    @Test func loadsCommitWithParsedDiffs() async {
        let files = #"[{"filename": "a.swift", "status": "modified", "additions": 2, "deletions": 1, "patch": "@@ -1 +1,2 @@\n-a\n+b\n+c"}, {"filename": "logo.png", "status": "added", "additions": 0, "deletions": 0}]"#
        let transport = StubTransport(replies: ["/repos/octo/revue/commits/abc123": .init(body: commitJSON(files: files))])
        let store = CommitStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()

        let commit = store.commit.value
        #expect(commit?.title == "Add pager" && commit?.body == "Long\nbody")
        #expect(commit?.parents.count == 2 && commit?.stats?.additions == 2)
        #expect(store.files.map(\.id) == ["a.swift", "logo.png"])
        #expect(store.files[0].lines.count == 4 && store.files[1].lines.isEmpty)
        #expect(store.filesTruncated == false)
    }

    @Test func commitWithoutFilesOrBodyIsFine() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/commits/abc123": .init(body: commitJSON(files: nil, message: "Only title"))])
        let store = CommitStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.commit.value?.body == "" && store.files.isEmpty)
    }

    @Test func missingCommitIsAnError() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/commits/abc123": .init(status: 422, body: #"{"message": "No commit found for SHA: abc123"}"#)])
        let store = CommitStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.commit.error as? GitHubError == .http(status: 422, message: "No commit found for SHA: abc123"))
        #expect(store.files.isEmpty)
    }
}
