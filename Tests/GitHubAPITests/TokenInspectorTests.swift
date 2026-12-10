import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct TokenInspectorTests {
    private let userBody = #"{"id": 1, "login": "octo", "name": "Octo", "avatar_url": null}"#

    @Test func detectsTokenKindByPrefix() {
        #expect(TokenKind(token: "ghp_abc") == .classic)
        #expect(TokenKind(token: "github_pat_abc") == .fineGrained)
        #expect(TokenKind(token: "gho_abc") == .oauth)
        #expect(TokenKind(token: "abc") == .unknown)
    }

    @Test func reportsMissingScopes() {
        #expect(TokenInspector.missingScopes(granted: ["repo", "admin:org"]) == [])
        #expect(TokenInspector.missingScopes(granted: ["gist"]) == ["repo", "read:org"])
    }

    @Test func classicTokenWithPartialSSO() async throws {
        let transport = StubTransport(replies: [
            "/user": .init(headers: ["X-OAuth-Scopes": "gist, repo",
                                     "GitHub-Authentication-Token-Expiration": "2027-01-02 03:04:05 UTC"], body: userBody),
            "/user/orgs": .init(headers: ["X-GitHub-SSO": "partial-results; organizations=1,2,3"], body: "[]")
        ])
        let report = try await TokenInspector.inspect(token: "ghp_x", client: GitHubClient(token: "ghp_x", transport: transport))
        #expect(report.user.login == "octo")
        #expect(report.kind == .classic)
        #expect(report.scopes == ["gist", "repo"])
        #expect(report.missingScopes == ["read:org"])
        #expect(report.sso == .partial(organizationCount: 3))
        #expect(report.expiresAt == Date(timeIntervalSince1970: 1_798_859_045))
    }

    @Test func fineGrainedTokenWithoutScopesHeader() async throws {
        let transport = StubTransport(replies: ["/user": .init(body: userBody), "/user/orgs": .init(status: 403)])
        let report = try await TokenInspector.inspect(token: "github_pat_x", client: GitHubClient(token: "github_pat_x", transport: transport))
        #expect(report.kind == .fineGrained)
        #expect(report.scopes == nil)
        #expect(report.missingScopes == [])
        #expect(report.sso == .authorized)
    }
}
