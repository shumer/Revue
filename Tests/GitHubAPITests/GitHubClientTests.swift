import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct GitHubClientTests {
    private func client(_ replies: [String: StubTransport.Reply]) -> GitHubClient {
        GitHubClient(token: "ghp_test", transport: StubTransport(replies: replies))
    }

    @Test func decodesSnakeCaseBodyAndExposesHeaders() async throws {
        let body = #"{"id": 7, "login": "octo", "name": null, "avatar_url": "https://example.com/a.png"}"#
        let response: GitHubResponse<User> = try await client(["/user": .init(headers: ["X-OAuth-Scopes": "repo"], body: body)]).get("user")
        #expect(response.value == User(id: 7, login: "octo", name: nil, avatarUrl: URL(string: "https://example.com/a.png")))
        #expect(response.headers["x-oauth-scopes"] == "repo")
    }

    @Test func mapsStatusCodesToErrors() async {
        let sso = "required; url=https://github.com/orgs/acme/sso?authorization_request=abc"
        let cases: [(StubTransport.Reply, GitHubError)] = [
            (.init(status: 401), .unauthorized),
            (.init(status: 403, headers: ["X-GitHub-SSO": sso]),
             .ssoRequired(authorizationURL: URL(string: "https://github.com/orgs/acme/sso?authorization_request=abc"))),
            (.init(status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1700000000"]),
             .rateLimited(resetAt: Date(timeIntervalSince1970: 1_700_000_000))),
            (.init(status: 404, body: #"{"message": "Not Found"}"#), .http(status: 404, message: "Not Found"))
        ]
        for (reply, expected) in cases {
            await #expect(throws: expected) {
                let _: GitHubResponse<User> = try await client(["/user": reply]).get("user")
            }
        }
    }

    @Test func parsesSSOHeader() {
        #expect(SSOHeader("partial-results; organizations=21955855,20582480") == .partialResults(organizationCount: 2))
        #expect(SSOHeader("required; url=https://github.com/x") == .required(URL(string: "https://github.com/x")))
        #expect(SSOHeader(nil) == nil)
    }
}
