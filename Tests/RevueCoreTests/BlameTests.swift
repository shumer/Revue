import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct BlameLayoutTests {
    private let repository = Repository(id: 1, name: "revue", fullName: "octo/revue", owner: Owner(login: "octo"),
                                        htmlUrl: URL(string: "https://github.com/octo/revue")!)

    private func range(_ first: Int, _ last: Int, _ oid: String) -> String {
        #"{"startingLine": \#(first), "endingLine": \#(last), "commit": {"oid": "\#(oid)", "messageHeadline": "M", "committedDate": "2026-12-01T10:00:00Z", "url": "https://github.com/c/\#(oid)", "author": null}}"#
    }

    private func ranges(_ json: String) throws -> [BlameRange] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([BlameRange].self, from: Data("[\(json)]".utf8))
    }

    @Test func linesMatchTheCodeViewNumbering() {
        #expect(BlameLayout.lines(of: "a\nb\n") == ["a", "b"])
        #expect(BlameLayout.lines(of: "a\n\nb") == ["a", "", "b"])
        #expect(BlameLayout.lines(of: "") == [""])
    }

    @Test func rowsCarryCommitsAndRangeStarts() throws {
        let rows = BlameLayout.rows(text: "one\ntwo\nthree\nfour\n", ranges: try ranges("\(range(1, 2, "a")), \(range(4, 9, "b")), \(range(7, 8, "c"))"))
        #expect(rows.map(\.commit?.oid) == ["a", "a", nil, "b"])
        #expect(rows.map(\.startsRange) == [true, false, false, true])
        #expect(rows.map(\.id) == [1, 2, 3, 4] && rows[2].text == "three")
    }

    @Test func browserLoadsBlameForTheOpenTextFileOnly() async {
        let tree = #"{"sha": "t", "truncated": false, "tree": [{"path": "a.swift", "type": "blob", "sha": "1", "size": 8}]}"#
        let blame = #"{"data": {"repository": {"object": {"blame": {"ranges": [\#(range(1, 2, "a"))]}}}}}"#
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/git/trees/main": [.init(body: tree)],
            "/repos/octo/revue/contents/a.swift": [.init(body: "one\ntwo\n")],
            "/graphql": [.init(body: #"{"errors": [{"message": "Forbidden"}]}"#), .init(body: blame)]
        ])
        let browser = RepositoryBrowser(repository: repository, client: GitHubClient(token: "t", transport: transport))
        await browser.loadBlame()
        #expect(transport.requests.isEmpty)

        await browser.loadTree()
        await browser.select(path: "a.swift")
        await browser.loadBlame()
        #expect(browser.blame.error as? GitHubError == .graphQL(message: "Forbidden"))
        await browser.loadBlame()
        #expect(browser.blame.value?.map(\.commit?.oid) == ["a", "a"])

        await browser.select(path: nil)
        #expect(browser.blame.value == nil && browser.blame.error == nil)
    }

    @Test func fileHistoryPagesThroughTheSharedStore() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/commits": .init(body: "[]")])
        let store = PagedStore(repository: repository, query: FileHistoryQuery(ref: "dev", path: "a.swift"),
                               client: GitHubClient(token: "t", transport: transport))
        await store.reload()
        let query = transport.requests.last?.url?.query()
        #expect(query?.contains("sha=dev") == true && query?.contains("path=a.swift") == true)
        #expect(store.items.isEmpty && store.state.value != nil)
    }
}
