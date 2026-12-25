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

    @Test func anAnswerThatCannotBeReadSaysWhatToDoAndQuotesNothingOfIt() throws {
        struct Wanted: Decodable { let login: String }
        let received = #"{"secret_field": "do-not-show"}"#
        let error = try #require(throws: DecodingError.self) { try JSONDecoder().decode(Wanted.self, from: Data(received.utf8)) }
        let text = ErrorText.describe(error)
        #expect(text.contains("could not read") && text.contains("Try again"))
        #expect(!text.contains("secret_field") && !text.contains("do-not-show") && !text.contains("login"))
    }
}
