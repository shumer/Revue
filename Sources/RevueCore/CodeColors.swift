import Foundation

/// A colored range of a highlighted text, in UTF-16 units.
public struct ColorRun: Sendable, Equatable {
    public let range: NSRange
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(range: NSRange, red: Double, green: Double, blue: Double) {
        self.range = range
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// Colors of code that is drawn line by line (the diff, blame). The lines are highlighted as one text,
/// so a string or a comment that spans lines keeps its color; this cuts the result back into lines.
public enum CodeColors {
    /// For every line, the runs that touch it, with ranges counted from the start of that line.
    /// `runs` are in order and refer to the lines joined with one line feed between them.
    public static func byLine(_ runs: [ColorRun], lines: [String]) -> [[ColorRun]] {
        var result: [[ColorRun]] = []
        result.reserveCapacity(lines.count)
        var offset = 0
        var next = 0
        for line in lines {
            let length = (line as NSString).length
            var own: [ColorRun] = []
            // Runs are in order, so the ones before this line are never looked at again.
            while next < runs.count, NSMaxRange(runs[next].range) <= offset { next += 1 }
            var index = next
            while index < runs.count, runs[index].range.location < offset + length {
                let run = runs[index]
                let start = max(run.range.location, offset) - offset
                let end = min(NSMaxRange(run.range), offset + length) - offset
                if end > start {
                    own.append(ColorRun(range: NSRange(location: start, length: end - start), red: run.red, green: run.green, blue: run.blue))
                }
                index += 1
            }
            result.append(own)
            offset += length + 1
        }
        return result
    }
}
