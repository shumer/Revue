import GitHubAPI
import RevueCore
import SwiftUI

/// Colors code that is drawn line by line (the diff, blame). The lines are highlighted as one text,
/// so a string or a comment that spans lines keeps its color, then the result is cut back into lines.
enum CodeLineHighlighter {
    /// One colored text per line, or nil when the language is unknown or the text is too large.
    nonisolated static func lines(_ texts: [String], path: String, dark: Bool) async -> [AttributedString]? {
        guard let language = CodeLanguage.name(forPath: path) else { return nil }
        let joined = texts.joined(separator: "\n")
        guard (joined as NSString).length <= CodeLanguage.highlightLimit,
              let runs = await SyntaxHighlighter.shared.colorRuns(for: joined, language: language, dark: dark) else { return nil }

        var result: [AttributedString] = []
        result.reserveCapacity(texts.count)
        var offset = 0
        var next = 0
        for line in texts {
            let length = (line as NSString).length
            var text = AttributedString(line)
            // Runs are in order, so the ones before this line are never looked at again.
            while next < runs.count, NSMaxRange(runs[next].range) <= offset { next += 1 }
            var index = next
            while index < runs.count, runs[index].range.location < offset + length {
                let run = runs[index]
                let start = max(run.range.location, offset) - offset
                let end = min(NSMaxRange(run.range), offset + length) - offset
                if end > start, let range = Range(NSRange(location: start, length: end - start), in: text) {
                    text[range].foregroundColor = Color(nsColor: run.color)
                }
                index += 1
            }
            result.append(text)
            offset += length + 1
        }
        return result
    }

    /// Colored text of a diff by `DiffLine.id`. Empty when there are no colors.
    nonisolated static func lines(of file: ReviewFile, dark: Bool) async -> [Int: AttributedString] {
        let code = file.lines.filter { $0.kind != .hunk }
        guard let colored = await lines(code.map(\.text), path: file.file.filename, dark: dark) else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(code.map(\.id), colored))
    }
}
