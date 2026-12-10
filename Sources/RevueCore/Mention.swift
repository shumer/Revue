import Foundation
import GitHubAPI

/// Mentioning a person in a comment: what is being typed after an "@", who fits it, and the text with
/// the login put in.
public enum Mention {
    /// The "@" with what follows it, and what follows it alone.
    public struct Query: Equatable, Sendable {
        public let range: Range<String.Index>
        public let typed: String
    }

    /// The login being typed right before the caret, if the caret stands in one. An "@" inside a word
    /// is an address or a package, not a mention.
    public static func query(in text: String, caret: String.Index) -> Query? {
        guard caret >= text.startIndex, caret <= text.endIndex else { return nil }
        var start = caret
        while start > text.startIndex {
            let before = text.index(before: start)
            guard isLoginCharacter(text[before]) else { break }
            start = before
        }
        guard start > text.startIndex else { return nil }
        let at = text.index(before: start)
        guard text[at] == "@" else { return nil }
        if at > text.startIndex {
            let previous = text[text.index(before: at)]
            if isLoginCharacter(previous) || previous == "@" || previous == "." { return nil }
        }
        return Query(range: at..<caret, typed: String(text[start..<caret]))
    }

    /// The people whose login fits what is typed: those that start with it, then those that contain it,
    /// each group in the order given. Nothing typed yet gives the first of the list.
    public static func suggestions(for typed: String, among people: [Owner], limit: Int = 6) -> [Owner] {
        guard !typed.isEmpty else { return Array(people.prefix(limit)) }
        let needle = typed.lowercased()
        let starting = people.filter { $0.login.lowercased().hasPrefix(needle) }
        let containing = people.filter { !$0.login.lowercased().hasPrefix(needle) && $0.login.lowercased().contains(needle) }
        return Array((starting + containing).prefix(limit))
    }

    /// The text with the login in place of what was typed, a space after it unless one is there, and
    /// how many characters from the start the caret then stands.
    public static func insert(_ login: String, in text: String, replacing range: Range<String.Index>) -> (text: String, caret: Int) {
        let head = text[..<range.lowerBound]
        let tail = text[range.upperBound...]
        let space = tail.first?.isWhitespace == true ? "" : " "
        let mention = "@\(login)\(space)"
        // Past the space, also when it was there already.
        let caret = head.count + mention.count + (space.isEmpty ? 1 : 0)
        return (head + mention + tail, caret)
    }

    /// Everyone worth offering, the people of the pull request before the rest of the repository,
    /// each once, without the one who is writing.
    public static func people(inPullRequest: [Owner], inRepository: [Owner], except viewer: String?) -> [Owner] {
        var seen = Set<String>()
        if let viewer { seen.insert(viewer.lowercased()) }
        return (inPullRequest + inRepository).filter { seen.insert($0.login.lowercased()).inserted }
    }

    /// GitHub logins are letters, digits and hyphens; managed accounts add an underscore.
    private static func isLoginCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "-" || character == "_")
    }
}
