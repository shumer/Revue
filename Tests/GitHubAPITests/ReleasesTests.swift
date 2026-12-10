import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct ReleasesTests {
    private let body = """
    {"tag_name": "v0.3.0", "html_url": "https://github.com/shumer/Revue/releases/tag/v0.3.0", "draft": false, "prerelease": false,
     "assets": [{"name": "Revue-0.3.0-41-macos.zip", "size": 1024,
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
}
