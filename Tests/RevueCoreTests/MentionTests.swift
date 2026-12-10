import Foundation
import GitHubAPI
import Testing
@testable import RevueCore

@Suite struct MentionTests {
    private func typed(_ text: String, caretAt offset: Int? = nil) -> String? {
        let caret = offset.map { text.index(text.startIndex, offsetBy: $0) } ?? text.endIndex
        return Mention.query(in: text, caret: caret)?.typed
    }

    @Test func aMentionIsReadRightBeforeTheCaret() {
        #expect(typed("@") == "")
        #expect(typed("@sud") == "sud")
        #expect(typed("Thanks @Sudipta-Das_d") == "Sudipta-Das_d")
        #expect(typed("line\n@a") == "a")
        #expect(typed("(@a") == "a")
        // The caret in the middle of the text, and in the middle of the login.
        #expect(typed("Hi @su, look", caretAt: 6) == "su")
        #expect(typed("Hi @sudipta", caretAt: 5) == "s")
        let text = "Hi @su there"
        let query = Mention.query(in: text, caret: text.index(text.startIndex, offsetBy: 6))
        #expect(query.map { String(text[$0.range]) } == "@su")
    }

    @Test func whatIsNotAMentionGivesNothing() {
        #expect(typed("") == nil)
        #expect(typed("hello") == nil)
        #expect(typed("@sud ") == nil)
        #expect(typed("@sud.") == nil)
        // An address, a doubled sign and a scoped package are not mentions.
        #expect(typed("mail me at a@b") == nil)
        #expect(typed("@@a") == nil)
        #expect(typed("see .@a") == nil)
        #expect(typed("Hi @su, look", caretAt: 2) == nil)
        // A caret from another, longer text does not crash.
        #expect(Mention.query(in: "@a", caret: "@abcdef".endIndex) == nil)
    }

    @Test func suggestionsPutAMatchingStartFirstAndStopAtTheLimit() {
        let people = ["Anirban-Deb", "sudipta-das", "Ievgen", "das-other", "SUD-two"].map { Owner(login: $0) }
        #expect(Mention.suggestions(for: "", among: people, limit: 2).map(\.login) == ["Anirban-Deb", "sudipta-das"])
        #expect(Mention.suggestions(for: "Sud", among: people).map(\.login) == ["sudipta-das", "SUD-two"])
        #expect(Mention.suggestions(for: "das", among: people).map(\.login) == ["das-other", "sudipta-das"])
        #expect(Mention.suggestions(for: "e", among: people, limit: 1).map(\.login) == ["Anirban-Deb"])
        #expect(Mention.suggestions(for: "zzz", among: people).isEmpty)
        #expect(Mention.suggestions(for: "a", among: []).isEmpty)
    }

    @Test func theLoginReplacesWhatWasTypedAndTheCaretLandsAfterIt() {
        let text = "Hi @su, look"
        let range = text.index(text.startIndex, offsetBy: 3)..<text.index(text.startIndex, offsetBy: 6)
        let result = Mention.insert("sudipta", in: text, replacing: range)
        #expect(result.text == "Hi @sudipta , look")
        #expect(result.caret == 12)

        let end = Mention.insert("sudipta", in: "@", replacing: "@".startIndex..<"@".endIndex)
        #expect(end.text == "@sudipta " && end.caret == 9)

        // A space that is there already is not doubled, and the caret goes past it.
        let spaced = "@s please"
        let before = Mention.insert("sudipta", in: spaced, replacing: spaced.startIndex..<spaced.index(spaced.startIndex, offsetBy: 2))
        #expect(before.text == "@sudipta please" && before.caret == 9)
    }

    @Test func peopleOfThePullRequestComeFirstEachOnceWithoutTheWriter() {
        let people = Mention.people(inPullRequest: [Owner(login: "author"), Owner(login: "Me"), Owner(login: "author")],
                                    inRepository: [Owner(login: "AUTHOR"), Owner(login: "other"), Owner(login: "me")],
                                    except: "me")
        #expect(people.map(\.login) == ["author", "other"])
        #expect(Mention.people(inPullRequest: [], inRepository: [Owner(login: "a")], except: nil).map(\.login) == ["a"])
    }
}
