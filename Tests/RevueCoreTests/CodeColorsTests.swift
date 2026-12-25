import Foundation
import RevueCore
import Testing

@Suite struct CodeColorsTests {
    private func run(_ location: Int, _ length: Int, red: Double = 1) -> ColorRun {
        ColorRun(range: NSRange(location: location, length: length), red: red, green: 0, blue: 0)
    }

    private func ranges(_ runs: [[ColorRun]]) -> [[[Int]]] {
        runs.map { $0.map { [$0.range.location, $0.range.length] } }
    }

    @Test func aRunInsideALineIsCountedFromTheStartOfThatLine() {
        // "let a" and "var b" joined with a line feed: the second line starts at 6.
        let cut = CodeColors.byLine([run(0, 3), run(6, 3, red: 0.5)], lines: ["let a", "var b"])
        #expect(ranges(cut) == [[[0, 3]], [[0, 3]]])
        #expect(cut[1].first?.red == 0.5)
    }

    @Test func aRunThatSpansLinesColorsEachOfThem() {
        // A comment from the middle of the first line to the middle of the third.
        let cut = CodeColors.byLine([run(2, 9)], lines: ["a /*", "b", "c */ d"])
        #expect(ranges(cut) == [[[2, 2]], [[0, 1]], [[0, 4]]])
    }

    @Test func emptyLinesAndLinesWithoutColorGetNothing() {
        let cut = CodeColors.byLine([run(1, 1)], lines: ["", "x", "", "y"])
        #expect(ranges(cut) == [[], [[0, 1]], [], []])
        #expect(CodeColors.byLine([], lines: ["a"]) == [[]])
        #expect(CodeColors.byLine([run(0, 1)], lines: []).isEmpty)
    }

    @Test func lengthsAreCountedTheWayTheHighlighterCountsThem() {
        // The emoji is two UTF-16 units, so the second line starts at 4, not at 3.
        let cut = CodeColors.byLine([run(4, 2)], lines: ["\u{1F600}a", "ok"])
        #expect(ranges(cut) == [[], [[0, 2]]])
    }

    @Test func aRunPastTheEndOfTheTextIsCutToTheLine() {
        let cut = CodeColors.byLine([run(1, 50)], lines: ["abc"])
        #expect(ranges(cut) == [[[1, 2]]])
    }
}
