import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct ReleasesTests {
    private let body = """
    {"id": 30, "tag_name": "v0.3.0", "name": "Revue 0.3.0", "body": "Notes", "author": {"login": "octo"}, "target_commitish": "main",
     "created_at": "2026-12-01T10:00:00Z", "published_at": "2026-12-01T11:00:00Z",
     "upload_url": "https://uploads.github.com/repos/shumer/Revue/releases/30/assets{?name,label}", "html_url": "https://github.com/shumer/Revue/releases/tag/v0.3.0", "draft": false, "prerelease": false,
     "assets": [{"id": 5, "name": "Revue-0.3.0-41-macos.zip", "size": 1024,
                 "browser_download_url": "https://github.com/shumer/Revue/releases/download/v0.3.0/Revue-0.3.0-41-macos.zip"}]}
    """

    @Test func readsTheLatestReleaseWithoutAnAccount() async throws {
        let transport = StubTransport(replies: ["/repos/shumer/Revue/releases/latest": .init(body: body)])
        let release = try await GitHubClient(token: nil, transport: transport).latestRelease(of: "shumer/Revue")

        #expect(release.tagName == "v0.3.0" && !release.draft && !release.prerelease)
        #expect(release.assets.map(\.name) == ["Revue-0.3.0-41-macos.zip"])
        #expect(release.assets.first?.size == 1024)
        // An anonymous client must not send a header at all, not an empty one.
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func aSignedInClientStillSendsItsToken() async throws {
        let transport = StubTransport(replies: ["/repos/shumer/Revue/releases/latest": .init(body: body)])
        _ = try await GitHubClient(token: "t", transport: transport).latestRelease(of: "shumer/Revue")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer t")
    }

    @Test func aRepositoryWithoutReleasesAndABrokenAnswerAreErrors() async {
        let missing = StubTransport(replies: ["/repos/shumer/Revue/releases/latest": .init(status: 404, body: #"{"message": "Not Found"}"#)])
        await #expect(throws: GitHubError.http(status: 404, message: "Not Found")) {
            try await GitHubClient(token: nil, transport: missing).latestRelease(of: "shumer/Revue")
        }
        let broken = StubTransport(replies: ["/repos/shumer/Revue/releases/latest": .init(body: #"{"tag_name": 3}"#)])
        await #expect(throws: (any Error).self) {
            try await GitHubClient(token: nil, transport: broken).latestRelease(of: "shumer/Revue")
        }
    }

    private func sent(_ request: URLRequest?) throws -> [String: Any] {
        let data = try #require(request?.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func listsReleasesAndTagsByPage() async throws {
        // A draft has no publication date, and GitHub may send no name and no description.
        let draft = #"{"id": 31, "tag_name": "v0.4.0", "html_url": "https://github.com/shumer/Revue/releases/tag/untagged-1", "draft": true, "prerelease": true, "assets": [], "name": null, "body": null, "published_at": null}"#
        let transport = StubTransport(replies: [
            "/repos/shumer/Revue/releases": .init(headers: ["Link": #"<https://api.github.com/x?page=3>; rel="last""#], body: "[\(draft), \(body)]"),
            "/repos/shumer/Revue/tags": .init(body: #"[{"name": "v0.3.0", "commit": {"sha": "abc"}}, {"name": "v0.2.0"}]"#)
        ])
        let client = GitHubClient(token: "t", transport: transport)
        let page = try await client.releases(of: "shumer/Revue", page: 2)

        #expect(page.items.map(\.id) == [31, 30] && page.pageCount == 3)
        #expect(page.items[0].draft && page.items[0].prerelease && page.items[0].name == nil && page.items[0].publishedAt == nil)
        #expect(page.items[1].name == "Revue 0.3.0" && page.items[1].author?.login == "octo" && page.items[1].assets.first?.id == 5)
        #expect(page.items[1].isLatest == nil)
        #expect(transport.requests.first?.url?.query()?.contains("page=2") == true)
        #expect(try await client.tags(of: "shumer/Revue", page: 1).items.map(\.name) == ["v0.3.0", "v0.2.0"])
    }

    @Test func generatesNotesAndCreatesChangesAndDeletesARelease() async throws {
        let transport = StubTransport(replies: [
            "/repos/shumer/Revue/releases/generate-notes": .init(body: ###"{"name": "v0.4.0", "body": "## What's Changed"}"###),
            "/repos/shumer/Revue/releases": .init(status: 201, body: body),
            "/repos/shumer/Revue/releases/30": .init(body: body)
        ])
        let client = GitHubClient(token: "t", transport: transport)

        let notes = try await client.generateReleaseNotes(in: "shumer/Revue", tag: "v0.4.0", target: "main", previousTag: nil)
        #expect(notes == ReleaseNotes(name: "v0.4.0", body: "## What's Changed"))
        var payload = try sent(transport.requests[0])
        #expect(payload["tag_name"] as? String == "v0.4.0" && payload["target_commitish"] as? String == "main")
        #expect(payload["previous_tag_name"] == nil)

        let draft = ReleaseDraft(tagName: "v0.4.0", targetCommitish: nil, name: "Revue 0.4.0", body: "Notes", draft: true, prerelease: false)
        #expect(try await client.createRelease(draft, in: "shumer/Revue").id == 30)
        payload = try sent(transport.requests[1])
        #expect(transport.requests[1].httpMethod == "POST")
        #expect(payload["tag_name"] as? String == "v0.4.0" && payload["name"] as? String == "Revue 0.4.0")
        #expect(payload["draft"] as? Bool == true && payload["prerelease"] as? Bool == false && payload["target_commitish"] == nil)

        _ = try await client.updateRelease(30, to: draft, in: "shumer/Revue")
        #expect(transport.requests[2].httpMethod == "PATCH")
        try await client.deleteRelease(30, in: "shumer/Revue")
        #expect(transport.requests[3].httpMethod == "DELETE" && transport.requests[3].url?.path() == "/repos/shumer/Revue/releases/30")
    }

    @Test func aRefusedReleaseCarriesTheReason() async {
        let transport = StubTransport(replies: ["/repos/shumer/Revue/releases": .init(status: 422, body: #"{"message": "Validation Failed"}"#)])
        let draft = ReleaseDraft(tagName: "v1", targetCommitish: nil, name: "", body: "", draft: false, prerelease: false)
        await #expect(throws: GitHubError.http(status: 422, message: "Validation Failed")) {
            try await GitHubClient(token: "t", transport: transport).createRelease(draft, in: "shumer/Revue")
        }
    }

    @Test func aFileGoesToTheUploadHostAsItIsAndComesBackFromTheAPI() async throws {
        let asset = #"{"id": 9, "name": "a b.zip", "size": 3, "browser_download_url": "https://github.com/shumer/Revue/releases/download/v0.3.0/a.b.zip"}"#
        let transport = StubTransport(replies: [
            "/repos/shumer/Revue/releases/latest": .init(body: body),
            "/repos/shumer/Revue/releases/30/assets": .init(status: 201, body: asset),
            "/repos/shumer/Revue/releases/assets/9": .init(body: "zip")
        ])
        let client = GitHubClient(token: "t", transport: transport)
        let release = try await client.latestRelease(of: "shumer/Revue")

        let uploaded = try await client.uploadAsset(Data("zip".utf8), name: "a b.zip", contentType: "application/zip", to: release)
        #expect(uploaded.id == 9)
        let request = transport.requests[1]
        #expect(request.url?.host() == "uploads.github.com" && request.url?.path() == "/repos/shumer/Revue/releases/30/assets")
        #expect(request.url?.query(percentEncoded: false) == "name=a b.zip")
        #expect(request.httpMethod == "POST" && request.httpBody == Data("zip".utf8))
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/zip")

        #expect(try await client.assetData(9, in: "shumer/Revue") == Data("zip".utf8))
        #expect(transport.requests[2].value(forHTTPHeaderField: "Accept") == "application/octet-stream")
    }

    @Test func theTokenIsNotSentToAnUploadHostThatIsNotGitHubs() async throws {
        let transport = StubTransport(replies: [:])
        let client = GitHubClient(token: "t", transport: transport)
        func release(uploadURL: String?) -> Release {
            Release(id: 1, tagName: "v1", htmlUrl: URL(string: "https://github.com/o/r")!, assets: [], uploadUrl: uploadURL)
        }
        for address in ["https://evil.example/repos/o/r/releases/1/assets{?name,label}", "http://uploads.github.com/repos/o/r/releases/1/assets", nil] {
            await #expect(throws: GitHubError.invalidResponse) {
                try await client.uploadAsset(Data(), name: "a", contentType: "text/plain", to: release(uploadURL: address))
            }
        }
        #expect(transport.requests.isEmpty)
    }
}
