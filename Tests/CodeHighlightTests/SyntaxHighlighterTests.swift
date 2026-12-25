import CodeHighlight
import Foundation
import RevueCore
import Testing

@Suite struct SyntaxHighlighterTests {
    private func firstRun(of code: String, language: String, dark: Bool) async -> ColorRun? {
        await SyntaxHighlighter.shared.colorRuns(for: code, language: language, dark: dark)?.first { $0.range.location == 0 }
    }

    /// The opening tag of PHP is "meta" to highlight.js, and the theme has a rule for a string inside
    /// "meta" too. Read wrongly, that rule colored the tag like a string on about every second launch.
    @Test func aMetaTokenHasTheColorOfMetaAndNotOfAString() async throws {
        let tag = try #require(await firstRun(of: "<?php\n\ndeclare(strict_types = 1);\n", language: "php", dark: false))
        #expect(tag.range.length == 5)
        // #4078f2, the blue of atom-one-light, not its green for strings.
        #expect(abs(tag.red - 0.25) < 0.02 && abs(tag.green - 0.47) < 0.02 && abs(tag.blue - 0.95) < 0.02)

        let dark = try #require(await firstRun(of: "<?php\n", language: "php", dark: true))
        // #61aeee in atom-one-dark.
        #expect(abs(dark.red - 0.38) < 0.02 && abs(dark.green - 0.68) < 0.02 && abs(dark.blue - 0.93) < 0.02)
    }

    @Test func aStringKeepsTheColorOfAString() async throws {
        let string = try #require(await firstRun(of: "\"text\"\n", language: "json", dark: false))
        // #50a14f.
        #expect(abs(string.red - 0.31) < 0.02 && abs(string.green - 0.63) < 0.02 && abs(string.blue - 0.31) < 0.02)
    }
}
