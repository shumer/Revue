import Foundation
import GitHubAPI
import RevueCore
import Testing

@Suite struct TokenReportTextTests {
    private func report(kind: TokenKind = .classic, missing: [String] = [], sso: SSOStatus = .authorized) -> TokenReport {
        TokenReport(user: User(id: 1, login: "octocat", name: nil, avatarUrl: nil), kind: kind, scopes: nil, missingScopes: missing, sso: sso, expiresAt: nil)
    }

    @Test func aTokenThatSeesEverythingHasNoWarnings() {
        #expect(report().warnings.isEmpty)
    }

    @Test func missingScopesAndHiddenOrganizationsAreNamed() {
        let warnings = report(missing: ["repo", "read:org"], sso: .partial(organizationCount: 2)).warnings
        #expect(warnings.count == 2)
        #expect(warnings[0].contains("repo, read:org"))
        #expect(warnings[1].contains("2 organization(s)"))
    }

    @Test func requiredSingleSignOnAndAFineGrainedTokenAreExplained() {
        let warnings = report(kind: .fineGrained, sso: .required(authorizationURL: nil)).warnings
        #expect(warnings.count == 2)
        #expect(warnings[0].contains("Single sign-on authorization is required"))
        #expect(warnings[1].contains("fine-grained"))
    }

    @Test func onlyAnHTTPSAddressWithAHostIsAccepted() {
        #expect(TokenReport.apiAddress(" https://api.github.com ")?.host() == "api.github.com")
        #expect(TokenReport.apiAddress("http://api.github.com") == nil)
        #expect(TokenReport.apiAddress("api.github.com") == nil)
        #expect(TokenReport.apiAddress("") == nil)
    }
}
