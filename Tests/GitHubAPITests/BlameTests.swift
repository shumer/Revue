import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct BlameTests {
    private let repository = Repository(id: 1, name: "revue", fullName: "octo/revue", owner: Owner(login: "octo"),
                                        htmlUrl: URL(string: "https://github.com/octo/revue")!)

    @Test func readsBlameRangesThroughGraphQL() async throws {
        let json = """
        {"data": {"repository": {"object": {"blame": {"ranges": [
          {"startingLine": 1, "endingLine": 3, "commit": {"oid": "abcdef123", "messageHeadline": "Add pager",
            "committedDate": "2026-12-01T10:00:00Z", "url": "https://github.com/octo/revue/commit/abcdef123",
            "author": {"name": "Octo Cat", "user": {"login": "octo", "avatarUrl": null}}}},
          {"startingLine": 4, "endingLine": 4, "commit": {"oid": "999", "messageHeadline": "Fix",
            "committedDate": "2026-12-02T10:00:00Z", "url": "https://github.com/octo/revue/commit/999",
            "author": {"name": "Someone", "user": null}}}]}}}}}
        """
        let transport = StubTransport(replies: ["/graphql": .init(body: json)])
        let ranges = try await GitHubClient(token: "t", transport: transport).blame(of: repository, ref: "main", path: "a/b.swift")

        #expect(ranges.map(\.endingLine) == [3, 4])
        #expect(ranges.map(\.commit.authorName) == ["octo", "Someone"])
        let data = try #require(transport.requests.first?.httpBody)
        let variables = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["variables"] as? [String: Any])
        #expect(variables["expression"] as? String == "main" && variables["path"] as? String == "a/b.swift")
        #expect(variables["owner"] as? String == "octo" && variables["name"] as? String == "revue")
    }

    @Test func missingRefOrFileIsAnError() async {
        let transport = StubTransport(sequences: ["/graphql": [
            .init(body: #"{"data": {"repository": {"object": null}}}"#),
            .init(body: #"{"data": {"repository": {"object": {}}}}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        await #expect(throws: GitHubError.http(status: 404, message: nil)) { try await client.blame(of: repository, ref: "gone", path: "a") }
        await #expect(throws: GitHubError.http(status: 404, message: nil)) { try await client.blame(of: repository, ref: "v1", path: "a") }
    }

    @Test func fileHistoryAddsThePath() async throws {
        let transport = StubTransport(replies: ["/repos/octo/revue/commits": .init(body: "[]")])
        let client = GitHubClient(token: "t", transport: transport)
        _ = try await client.commits(of: repository, ref: "main", path: "docs/a b.md", page: 2, perPage: 30)
        let query = try #require(transport.requests.last?.url?.query(percentEncoded: false))
        #expect(query.contains("sha=main") && query.contains("path=docs/a b.md") && query.contains("page=2") && query.contains("per_page=30"))

        _ = try await client.commits(of: repository, ref: "main", page: 1)
        #expect(transport.requests.last?.url?.query()?.contains("path=") == false)
    }
}
