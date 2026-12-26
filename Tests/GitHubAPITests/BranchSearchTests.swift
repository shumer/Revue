import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct BranchSearchTests {
    private let repository = Repository(id: 1, name: "revue", fullName: "octo/revue", owner: Owner(login: "octo"),
                                        htmlUrl: URL(string: "https://github.com/octo/revue")!)

    @Test func asksGitHubForTheBranchesThatContainTheText() async throws {
        let json = """
        {"data": {"repository": {"refs": {"nodes": [{"name": "IR-11056-landing-pages"}, {"name": "IR-11056-fix"}]}}}}
        """
        let transport = StubTransport(replies: ["/graphql": .init(body: json)])
        let names = try await GitHubClient(token: "t", transport: transport).searchBranches(of: repository, matching: "11056")

        #expect(names == ["IR-11056-landing-pages", "IR-11056-fix"])
        let data = try #require(transport.requests.first?.httpBody)
        let variables = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["variables"] as? [String: Any])
        #expect(variables["text"] as? String == "11056" && variables["limit"] as? Int == 50)
        #expect(variables["owner"] as? String == "octo" && variables["name"] as? String == "revue")
    }

    @Test func noMatchIsAnEmptyListAndAHiddenRepositoryIsNotFound() async throws {
        let empty = StubTransport(replies: ["/graphql": .init(body: #"{"data": {"repository": {"refs": {"nodes": []}}}}"#)])
        #expect(try await GitHubClient(token: "t", transport: empty).searchBranches(of: repository, matching: "zzz").isEmpty)

        let hidden = StubTransport(replies: ["/graphql": .init(body: #"{"data": {"repository": null}}"#)])
        await #expect(throws: GitHubError.http(status: 404, message: nil)) {
            try await GitHubClient(token: "t", transport: hidden).searchBranches(of: repository, matching: "")
        }
    }
}
