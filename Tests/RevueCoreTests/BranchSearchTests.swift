import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct BranchSearchTests {
    private let repository = Repository(id: 1, name: "revue", fullName: "octo/revue", owner: Owner(login: "octo"),
                                        htmlUrl: URL(string: "https://github.com/octo/revue")!)

    private func reply(_ names: [String]) -> String {
        let nodes = names.map { #"{"name": "\#($0)"}"# }.joined(separator: ",")
        return #"{"data": {"repository": {"refs": {"nodes": [\#(nodes)]}}}}"#
    }

    private func sentText(_ transport: StubTransport) throws -> String? {
        let data = try #require(transport.requests.last?.httpBody)
        let variables = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["variables"] as? [String: Any]
        return variables?["text"] as? String
    }

    @Test func listsTheFirstBranchesThenTheOnesFoundForTheText() async throws {
        let transport = StubTransport(replies: ["/graphql": .init(body: reply(["develop", "main"]))])
        let search = BranchSearch(client: GitHubClient(token: "t", transport: transport), delay: .zero)

        await search.update(repository: repository, text: "")
        #expect(search.names.value == ["develop", "main"])
        #expect(try sentText(transport) == "")

        await search.update(repository: repository, text: " 11056 ")
        #expect(try sentText(transport) == "11056" && transport.requests.count == 2)
    }

    @Test func aFailureIsShownAndATextThatChangedAsksNothing() async throws {
        let failing = StubTransport(replies: ["/graphql": .init(status: 500, body: "{}")])
        let failed = BranchSearch(client: GitHubClient(token: "t", transport: failing), delay: .zero)
        await failed.update(repository: repository, text: "")
        #expect(failed.names.error != nil)

        let transport = StubTransport(replies: ["/graphql": .init(body: reply(["main"]))])
        let search = BranchSearch(client: GitHubClient(token: "t", transport: transport), delay: .seconds(60))
        let typing = Task { await search.update(repository: repository, text: "ma") }
        typing.cancel()
        await typing.value
        #expect(transport.requests.isEmpty && search.names.isLoading)
    }
}
