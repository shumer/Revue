import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct RepositoriesTests {
    private let repository = Repository(id: 1, name: "revue", fullName: "octo/revue", owner: Owner(login: "octo"),
                                        htmlUrl: URL(string: "https://github.com/octo/revue")!)

    private let repositoryJSON = """
        {"id": 5, "name": "revue", "full_name": "octo/revue", "owner": {"login": "octo", "avatar_url": null},
          "private": true, "description": null, "default_branch": "main", "fork": false, "archived": false,
          "pushed_at": "2026-12-01T10:00:00Z", "language": "Swift", "html_url": "https://github.com/octo/revue"}
        """

    @Test func listsOrganizationRepositoriesAndDetectsNextPage() async throws {
        let link = #"<https://api.github.com/orgs/acme/repos?page=2>; rel="next""#
        let transport = StubTransport(replies: ["/orgs/acme/repos": .init(headers: ["Link": link], body: "[\(repositoryJSON)]")])
        let page = try await GitHubClient(token: "t", transport: transport)
            .repositories(of: RepositoryScope(kind: .organization, login: "acme"), page: 1, perPage: 10)

        #expect(page.hasNext)
        #expect(page.items.first?.isPrivate == true)
        #expect(page.items.first?.pushedAt == Date(timeIntervalSince1970: 1_796_119_200))
        let query = try #require(transport.requests.first?.url?.query())
        #expect(query.contains("per_page=10") && query.contains("page=1") && query.contains("sort=pushed"))
    }

    @Test func listsOnlyOwnedRepositoriesForTheUser() async throws {
        let transport = StubTransport(replies: ["/user/repos": .init(body: "[]")])
        let page = try await GitHubClient(token: "t", transport: transport)
            .repositories(of: RepositoryScope(kind: .user, login: "octo"), page: 2)
        #expect(page.items.isEmpty && !page.hasNext)
        #expect(transport.requests.first?.url?.query()?.contains("affiliation=owner") == true)
    }

    @Test func searchesByNameInsideOneOwner() async throws {
        let transport = StubTransport(replies: ["/search/repositories": .init(body: #"{"total_count": 1, "items": [\#(repositoryJSON)]}"#)])
        let client = GitHubClient(token: "t", transport: transport)
        let page = try await client.searchRepositories(in: RepositoryScope(kind: .organization, login: "acme"), name: "rev", page: 1)
        #expect(page.items.map(\.name) == ["revue"])
        #expect(page.pageCount == 1)
        let items = URLComponents(url: try #require(transport.requests.first?.url), resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.first { $0.name == "q" }?.value == "rev in:name fork:true org:acme")

        _ = try await client.searchRepositories(in: RepositoryScope(kind: .user, login: "octo"), name: "x", page: 1)
        #expect(transport.requests.last?.url?.query()?.contains("user:octo") == true)

        // Several owners go into one query, and those that would make it too long for GitHub are left out.
        let owners = [RepositoryScope(kind: .user, login: "octo")] + (0..<40).map { RepositoryScope(kind: .organization, login: "organization-\($0)") }
        _ = try await client.searchRepositories(in: owners, name: "x", page: 1)
        let query = URLComponents(url: try #require(transport.requests.last?.url), resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? ""
        #expect(query.hasPrefix("x in:name fork:true user:octo org:organization-0 org:organization-1 ") && query.count <= 256)
        #expect(!query.contains("organization-39"))
    }

    @Test func listsOrganizations() async throws {
        let transport = StubTransport(replies: ["/user/orgs": .init(body: #"[{"login": "acme", "avatar_url": "https://example.com/a.png"}]"#)])
        let page = try await GitHubClient(token: "t", transport: transport).organizations(page: 1)
        #expect(page.items == [Owner(login: "acme", avatarUrl: URL(string: "https://example.com/a.png"))])
    }

    @Test func readsThePageCountFromTheLastLink() {
        let link = #"<https://api.github.com/x?per_page=30&page=2>; rel="next", <https://api.github.com/x?per_page=30&page=12>; rel="last""#
        #expect(GitHubClient.lastPage(link) == 12)
        #expect(GitHubClient.lastPage(#"<https://api.github.com/x?per_page=30&page=1>; rel="prev""#) == nil)
        #expect(GitHubClient.lastPage(nil) == nil)
    }

    @Test func lastPageHasNoNext() {
        #expect(!GitHubClient.hasNextPage(#"<https://api.github.com/x?page=1>; rel="prev""#))
        #expect(!GitHubClient.hasNextPage(nil))
    }

    @Test func treeAndFilePathsKeepSlashesAndEncodeSpaces() async throws {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/git/trees/feature/login": .init(body: #"{"sha": "abc", "truncated": true, "tree": [{"path": "a b.txt", "type": "blob", "sha": "1", "size": 3}]}"#),
            "/repos/octo/revue/contents/docs/a b.txt": .init(body: "hi\n")
        ])
        let client = GitHubClient(token: "t", transport: transport)
        let tree = try await client.tree(of: repository, ref: "feature/login")
        #expect(tree.truncated)
        #expect(tree.tree == [.init(path: "a b.txt", type: "blob", sha: "1", size: 3)])

        let data = try await client.fileData(in: repository, path: "docs/a b.txt", ref: "feature/login")
        #expect(String(decoding: data, as: UTF8.self) == "hi\n")
        let fileRequest = try #require(transport.requests.last)
        #expect(fileRequest.url?.absoluteString.contains("a%20b.txt") == true)
        #expect(fileRequest.value(forHTTPHeaderField: "Accept") == "application/vnd.github.raw+json")
    }

    @Test func commitTitleIsTheFirstLine() async throws {
        let body = """
        [{"sha": "abc", "html_url": "https://github.com/octo/revue/commit/abc", "author": null,
          "commit": {"message": "Fix login\\n\\nLong text", "author": {"name": "Octo", "date": "2026-12-01T10:00:00Z"}}}]
        """
        let transport = StubTransport(replies: ["/repos/octo/revue/commits": .init(body: body)])
        let page = try await GitHubClient(token: "t", transport: transport).commits(of: repository, ref: "main", page: 1)
        #expect(page.items.first?.title == "Fix login")
        #expect(page.items.first?.author == nil)
    }

    @Test func notModifiedAnswerReusesTheStoredBody() async throws {
        let user = #"{"id": 1, "login": "octo", "name": null, "avatar_url": null}"#
        let transport = StubTransport(sequences: ["/user": [.init(headers: ["ETag": "\"v1\""], body: user), .init(status: 304, body: "")]])
        let client = GitHubClient(token: "t", transport: transport)
        let first: GitHubResponse<User> = try await client.get("user")
        let second: GitHubResponse<User> = try await client.get("user")
        #expect(first.value == second.value)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "If-None-Match") == nil)
        #expect(transport.requests.last?.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
    }
}
