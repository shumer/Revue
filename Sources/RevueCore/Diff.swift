import Foundation
import GitHubAPI

/// A place in a diff a comment can be attached to.
public struct DiffAnchor: Hashable, Sendable {
    public let line: Int
    public let side: DiffSide

    public init(line: Int, side: DiffSide) {
        self.line = line
        self.side = side
    }
}

public struct DiffLine: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The "@@ -1,4 +1,6 @@" line that starts a hunk.
        case hunk
        case context, addition, deletion
    }

    /// Position in the patch, stable for one file.
    public let id: Int
    public let kind: Kind
    public let oldNumber: Int?
    public let newNumber: Int?
    /// The line without its leading marker.
    public let text: String

    /// How many characters of `text` are indentation. A wrapped line continues under its code, not under this.
    public var indentation: Int { Self.indentation(of: text) }

    /// The same for a line of code that is not part of a diff: a file, a blame.
    public static func indentation(of text: String) -> Int {
        text.prefix { $0 == " " || $0 == "\t" }.count
    }

    /// Where GitHub attaches a comment on this line. A hunk header takes none.
    public var anchor: DiffAnchor? {
        switch kind {
        case .hunk: nil
        case .deletion: oldNumber.map { DiffAnchor(line: $0, side: .left) }
        case .context, .addition: newNumber.map { DiffAnchor(line: $0, side: .right) }
        }
    }
}

public enum DiffParser {
    /// The last lines of the hunk a comment was written on: the commented line and a few before it.
    public static func tail(ofHunk hunk: String, lines count: Int = 4) -> [DiffLine] {
        Array(parse(hunk).filter { $0.kind != .hunk }.suffix(count))
    }

    /// Turns the `patch` of a changed file into lines with their numbers on both sides.
    public static func parse(_ patch: String) -> [DiffLine] {
        var lines: [DiffLine] = []
        var old = 0, new = 0
        var insideHunk = false
        for raw in patch.split(separator: "\n", omittingEmptySubsequences: false) {
            let id = lines.count
            if raw.hasPrefix("@@"), let start = hunkStart(raw) {
                (old, new) = start
                insideHunk = true
                lines.append(DiffLine(id: id, kind: .hunk, oldNumber: nil, newNumber: nil, text: String(raw)))
                continue
            }
            // Text before the first hunk and "\ No newline at end of file" are not lines of the file.
            guard insideHunk, !raw.hasPrefix("\\") else { continue }
            let text = String(raw.dropFirst())
            switch raw.first {
            case "+":
                lines.append(DiffLine(id: id, kind: .addition, oldNumber: nil, newNumber: new, text: text))
                new += 1
            case "-":
                lines.append(DiffLine(id: id, kind: .deletion, oldNumber: old, newNumber: nil, text: text))
                old += 1
            case " ":
                lines.append(DiffLine(id: id, kind: .context, oldNumber: old, newNumber: new, text: text))
                old += 1
                new += 1
            default:
                // A patch never ends a hunk with an empty string except after the final newline.
                continue
            }
        }
        return lines
    }

    /// The first line numbers of a hunk header such as "@@ -12,7 +14,9 @@ func name()".
    private static func hunkStart(_ header: Substring) -> (Int, Int)? {
        guard let match = header.firstMatch(of: /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/),
              let old = Int(match.1), let new = Int(match.2) else { return nil }
        return (old, new)
    }
}
