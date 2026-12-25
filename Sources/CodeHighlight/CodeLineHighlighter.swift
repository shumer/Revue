import GitHubAPI
import RevueCore
import SwiftUI

/// Colors code that is drawn line by line (the diff, blame). The lines are highlighted as one text,
/// so a string or a comment that spans lines keeps its color, then the result is cut back into lines.
public enum CodeLineHighlighter {
    /// One colored text per line, or nil when the language is unknown or the text is too large.
    public nonisolated static func lines(_ texts: [String], path: String, dark: Bool) async -> [AttributedString]? {
        guard let language = CodeLanguage.name(forPath: path) else { return nil }
        let joined = texts.joined(separator: "\n")
        guard (joined as NSString).length <= CodeLanguage.highlightLimit,
              let runs = await SyntaxHighlighter.shared.colorRuns(for: joined, language: language, dark: dark) else { return nil }

        return zip(texts, CodeColors.byLine(runs, lines: texts)).map { line, runs in
            var text = AttributedString(line)
            for run in runs {
                if let range = Range(run.range, in: text) { text[range].foregroundColor = Color(.sRGB, red: run.red, green: run.green, blue: run.blue) }
            }
            return text
        }
    }

    /// Colored text of a diff by `DiffLine.id`. Empty when there are no colors.
    public nonisolated static func lines(of file: ReviewFile, dark: Bool) async -> [Int: AttributedString] {
        let code = file.lines.filter { $0.kind != .hunk }
        guard let colored = await lines(code.map(\.text), path: file.file.filename, dark: dark) else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(code.map(\.id), colored))
    }
}
