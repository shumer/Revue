import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct RepositoryStoresTests {
    private let preferencesURL = FileManager.default.temporaryDirectory.appending(path: "revue-tests-\(UUID().uuidString)/preferences.json")
    private let repository = Repository(id: 1, name: "revue", fullName: "octo/revue", owner: Owner(login: "octo"),
                                        htmlUrl: URL(string: "https://github.com/octo/revue")!)

    private func repositoryJSON(_ id: Int, _ name: String) -> String {
        """
        {"id": \(id), "name": "\(name)", "full_name": "octo/\(name)", "owner": {"login": "octo"}, "private": false,
         "default_branch": "main", "fork": false, "archived": false, "html_url": "https://github.com/octo/\(name)"}
        """
    }

    private func client(_ transport: StubTransport) -> GitHubClient {
        GitHubClient(token: "t", transport: transport)
    }

    private func account(_ login: String = "octo") -> Account {
        Account(login: login, name: nil, avatarURL: nil, apiBaseURL: GitHubClient.defaultBaseURL, tokenKind: .classic)
    }

    private func listStore() -> RepositoryListStore {
        RepositoryListStore(archive: .init(fileURL: preferencesURL))
    }

    @Test func loadsOwnersAndRecentRepositoriesOfTheUser() async throws {
        let transport = StubTransport(replies: [
            "/user/orgs": .init(body: #"[{"login": "zeta"}, {"login": "Acme"}]"#),
            "/user/repos": .init(body: "[\(repositoryJSON(1, "alpha"))]")
        ])
        let store = listStore()
        await store.load(account: account(), client: client(transport))
        #expect(store.scopes.map(\.login) == ["octo", "Acme", "zeta"])
        #expect(store.selectedScope?.kind == .user)
        #expect(store.recent.value?.map(\.name) == ["alpha"])
        let recentRequest = try #require(transport.requests.first { $0.url?.path == "/user/repos" })
        #expect(recentRequest.url?.query()?.contains("per_page=10") == true)
    }

    @Test func rememberedOrganizationAndFavoritesSurviveRestart() async throws {
        let octo = account()
        let transport = StubTransport(replies: [
            "/user/orgs": .init(body: #"[{"login": "acme"}]"#),
            "/user/repos": .init(body: "[]"),
            "/orgs/acme/repos": .init(body: "[\(repositoryJSON(2, "beta"))]")
        ])
        let store = listStore()
        await store.load(account: octo, client: client(transport))
        await store.select(scope: RepositoryScope(kind: .organization, login: "acme"))
        #expect(store.recent.value?.map(\.name) == ["beta"])
        try store.toggleStar(repository)
        try store.toggleStar(repository)
        try store.toggleStar(repository)

        let restored = listStore()
        await restored.load(account: octo, client: client(transport))
        #expect(restored.selectedScope == RepositoryScope(kind: .organization, login: "acme"))
        #expect(restored.recent.value?.map(\.name) == ["beta"])
        #expect(restored.starred == [repository])

        // Another account starts clean.
        await restored.load(account: account("other"), client: client(transport))
        #expect(restored.starred.isEmpty)
        #expect(restored.selectedScope?.login == "other")
    }

    @Test func recentFailureIsReportedAndOwnersStillWork() async {
        let transport = StubTransport(replies: ["/user/orgs": .init(status: 403), "/user/repos": .init(status: 401)])
        let store = listStore()
        await store.load(account: account(), client: client(transport))
        #expect(store.recent.error as? GitHubError == .unauthorized)
        #expect(store.scopes.map(\.login) == ["octo"])
    }

    @Test func searchStorePagesSearchesAndSwitchesOwner() async {
        let links = #"<https://api.github.com/orgs/acme/repos?per_page=30&page=2>; rel="next", <https://api.github.com/orgs/acme/repos?per_page=30&page=7>; rel="last""#
        let transport = StubTransport(sequences: [
            "/orgs/acme/repos": [.init(headers: ["Link": links], body: "[\(repositoryJSON(1, "alpha"))]"), .init(body: "[\(repositoryJSON(2, "beta"))]")],
            "/orgs/other/repos": [.init(body: "[]")],
            "/search/repositories": [.init(body: #"{"total_count": 45, "items": [\#(repositoryJSON(3, "gamma"))]}"#),
                                     .init(status: 422, body: #"{"message": "Validation Failed"}"#)]
        ])
        let acme = RepositoryScope(kind: .organization, login: "acme")
        let store = PagedStore(scope: acme, client: client(transport))
        await store.load(RepositoryQuery(scope: acme))
        #expect(store.page == 1 && store.pageCount == 7)

        await store.go(toPage: 7)
        #expect(store.items.map(\.name) == ["beta"])
        #expect(store.page == 7 && store.pageCount == 7)
        await store.go(toPage: 8)
        #expect(store.page == 7)
        #expect(transport.requests.last?.url?.query()?.contains("page=7") == true)

        await store.load(RepositoryQuery(scope: acme, name: " gam "))
        #expect(store.items.map(\.name) == ["gamma"])
        #expect(store.page == 1 && store.pageCount == 2)
        await store.load(RepositoryQuery(scope: acme, name: "bad"))
        #expect(store.items.isEmpty)
        #expect(store.state.error as? GitHubError == .http(status: 422, message: "Validation Failed"))

        await store.load(RepositoryQuery(scope: RepositoryScope(kind: .organization, login: "other")))
        #expect(store.items.isEmpty && store.pageCount == 1)
        #expect(transport.requests.last?.url?.path == "/orgs/other/repos")
    }

    @Test func browserOpensReadmeAndSwitchesFiles() async {
        let tree = #"{"sha": "s", "truncated": false, "tree": [{"path": "README.md", "type": "blob", "sha": "1", "size": 7}, {"path": "big.bin", "type": "blob", "sha": "2", "size": 5000000}, {"path": "src", "type": "tree", "sha": "3"}]}"#
        let transport = StubTransport(replies: [
            "/repos/octo/revue/git/trees/main": .init(body: tree),
            "/repos/octo/revue/contents/README.md": .init(body: "# Revue")
        ])
        let browser = RepositoryBrowser(repository: repository, client: client(transport))
        await browser.loadTree()
        #expect(browser.selectedPath == "README.md")
        #expect(browser.file.value == .text("# Revue"))

        await browser.select(path: "big.bin")
        #expect(browser.file.value == .tooLarge(size: 5_000_000))
        #expect(browser.webURL(for: "big.bin").absoluteString == "https://github.com/octo/revue/blob/main/big.bin")
        #expect(browser.webURL(for: "src").absoluteString == "https://github.com/octo/revue/tree/main/src")

        await browser.select(path: "src")
        #expect(browser.file.value == nil)
    }

    @Test func browserReportsTreeFailureAndTheCommitsOfABranchAreAPagedList() async {
        let commit = #"[{"sha": "abc", "html_url": "https://github.com/octo/revue/commit/abc", "commit": {"message": "One"}}]"#
        let next = #"<https://api.github.com/x?page=2>; rel="next", <https://api.github.com/x?page=2>; rel="last""#
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/git/trees/main": [.init(status: 404, body: #"{"message": "Not Found"}"#)],
            "/repos/octo/revue/commits": [.init(headers: ["Link": next], body: commit), .init(body: commit)]
        ])
        let browser = RepositoryBrowser(repository: repository, client: client(transport))
        await browser.loadTree()
        #expect(browser.tree.error as? GitHubError == .http(status: 404, message: "Not Found"))

        // Without a path the query lists every commit of the branch, with the same pager as a file history.
        let store = PagedStore(repository: repository, query: FileHistoryQuery(ref: "main"), client: client(transport))
        await store.reload()
        #expect(store.items.count == 1 && store.pageCount == 2)
        #expect(transport.requests.last?.url?.query()?.contains("path=") == false)
        await store.go(toPage: 2)
        #expect(store.page == 2 && store.items.count == 1)
    }
}
