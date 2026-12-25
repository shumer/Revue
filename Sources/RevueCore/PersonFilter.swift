import GitHubAPI

/// Who a picker of people offers: to ask for a review, to assign.
public enum PersonFilter {
    public struct Offer: Equatable, Sendable {
        /// The people of the repository that match, in the order GitHub listed them.
        public let listed: [Owner]
        /// What was typed, offered as a login of its own when nobody listed has exactly it. The list
        /// holds the first people of a repository only, and anyone else can still be named.
        public let typed: String?
    }

    public static func offer(from people: [Owner], excluded: Set<String>, typed text: String) -> Offer {
        let typed = text.trimmingCharacters(in: .whitespaces)
        let listed = people.filter { person in
            !excluded.contains(person.login) && (typed.isEmpty || person.login.localizedCaseInsensitiveContains(typed))
        }
        let isListed = listed.contains { $0.login.caseInsensitiveCompare(typed) == .orderedSame }
        return Offer(listed: listed, typed: typed.isEmpty || isListed ? nil : typed)
    }
}
