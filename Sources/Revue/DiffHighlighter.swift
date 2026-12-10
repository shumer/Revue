import GitHubAPI
import RevueCore
import SwiftUI

/// Colors the lines of a diff. The file is highlighted as one text, so a string or a comment
/// that spans lines keeps its color, then the result is cut back into lines.
enum DiffHighlighter {
    /// Colored text by `DiffLine.id`. Empty when the language is unknown or the diff is too large.
    nonisolated static func lines(of file: ReviewFile, dark: Bool) async -> [Int: AttributedString] {
        guard let language = CodeLanguage.name(forPath: file.file.filename) else { return [:] }
        let code = file.lines.filter { $0.kind != .hunk }
        let joined = code.map(\.text).joined(separator: "\n")
        guard (joined as NSString).length <= CodeLanguage.highlightLimit,
              let runs = await SyntaxHighlighter.shared.colorRuns(for: joined, language: language, dark: dark) else { return [:] }

        var result: [Int: AttributedString] = [:]
        var offset = 0
        var next = 0
        for line in code {
            let length = (line.text as NSString).length
            var text = AttributedString(line.text)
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
            result[line.id] = text
            offset += length + 1
        }
        return result
    }
}
