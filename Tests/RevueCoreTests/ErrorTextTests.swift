import Foundation
import GitHubAPI
import RevueCore
import Testing

@Suite struct ErrorTextTests {
    @Test func saysWhatToDoAboutARejectedToken() {
        #expect(ErrorText.describe(GitHubError.unauthorized).contains("has not expired"))
    }

    @Test func aMissingPrivateRepositoryIsExplainedAsNoAccess() {
        #expect(ErrorText.describe(GitHubError.http(status: 404, message: "Not Found")).contains("no access"))
    }

    @Test func aRefusalCarriesTheReasonGitHubGave() {
        #expect(ErrorText.describe(GitHubError.http(status: 422, message: "Can not approve your own pull request"))
            == "GitHub refused this: Can not approve your own pull request")
        #expect(ErrorText.describe(GitHubError.http(status: 500, message: nil)) == "GitHub answered 500.")
    }

    @Test func anErrorThatDescribesItselfIsReadAsIs() {
        struct Own: LocalizedError { var errorDescription: String? { "Said by the error." } }
        #expect(ErrorText.describe(Own()) == "Said by the error.")
    }
}
