import Foundation
import GitHubAPI

/// One line of a file with the commit that last changed it.
public struct BlameLine: Identifiable, Equatable, Sendable {
    /// The line number, starting at 1.
    public let id: Int
    public let text: String
    /// Nil when GitHub's blame does not cover the line.
    public let commit: BlameRange.Commit?
    /// True on the first line of a run of lines from one commit; the commit is written out there.
    public let startsRange: Bool
}

public enum BlameLayout {
    /// The lines of a text as the code view numbers them. A final newline does not start a line.
    public static func lines(of text: String) -> [String] {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.count > 1, lines.last == "" { lines.removeLast() }
        return lines
    }

    public static func rows(text: String, ranges: [BlameRange]) -> [BlameLine] {
        let lines = lines(of: text)
        var commits = [BlameRange.Commit?](repeating: nil, count: lines.count)
        var starts = Set<Int>()
        for range in ranges {
            // Blame is for the commit on screen, but never trust the numbers to fit the text.
            let first = max(range.startingLine, 1), last = min(range.endingLine, lines.count)
            guard first <= last else { continue }
            starts.insert(first)
            for line in first...last { commits[line - 1] = range.commit }
        }
        return lines.enumerated().map { index, text in
            BlameLine(id: index + 1, text: text, commit: commits[index], startsRange: starts.contains(index + 1))
        }
    }
}

/// The history of one ref: of one file or folder on it, or of everything when there is no path.
public struct FileHistoryQuery: Equatable, Sendable {
    public let ref: String
    public let path: String?

    public init(ref: String, path: String? = nil) {
        self.ref = ref
        self.path = path
    }
}

extension PagedStore where Query == FileHistoryQuery, Item == CommitSummary {
    public convenience init(repository: Repository, query: FileHistoryQuery, client: GitHubClient) {
        self.init(query: query) { query, page in
            try await client.commits(of: repository, ref: query.ref, path: query.path, page: page, perPage: 30)
        }
    }
}
