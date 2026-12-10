import AppKit
import Highlightr

/// A colored range of a highlighted text, in UTF-16 units.
struct ColorRun: Sendable {
    let range: NSRange
    let red: Double
    let green: Double
    let blue: Double

    var color: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

/// The only place that talks to Highlightr. Runs off the main thread, because large files take a while.
actor SyntaxHighlighter {
    static let shared = SyntaxHighlighter()

    private var engines: [Bool: Highlightr] = [:]

    /// Colors for the code, or nil when the language is unknown to highlight.js or the result does not line up.
    func colorRuns(for code: String, language: String, dark: Bool) -> [ColorRun]? {
        guard let engine = engine(dark: dark), let highlighted = engine.highlight(code, as: language) else { return nil }
        // Ranges are applied to the original text, so the highlighted copy must be the same text.
        guard highlighted.string == code else { return nil }
        var runs: [ColorRun] = []
        highlighted.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: highlighted.length)) { value, range, _ in
            guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return }
            runs.append(ColorRun(range: range, red: color.redComponent, green: color.greenComponent, blue: color.blueComponent))
        }
        return runs
    }

    private func engine(dark: Bool) -> Highlightr? {
        if let engine = engines[dark] { return engine }
        guard let engine = Highlightr(), engine.setTheme(to: dark ? "atom-one-dark" : "atom-one-light") else { return nil }
        engines[dark] = engine
        return engine
    }
}
