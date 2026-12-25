import Highlightr
import RevueCore
#if canImport(AppKit)
import AppKit
private typealias PlatformColor = NSColor
#else
import UIKit
private typealias PlatformColor = UIColor
#endif

/// The only place that talks to Highlightr. Runs off the main thread, because large files take a while.
public actor SyntaxHighlighter {
    public static let shared = SyntaxHighlighter()

    private var engines: [Bool: Highlightr] = [:]

    /// Colors for the code, or nil when the language is unknown to highlight.js or the result does not line up.
    public func colorRuns(for code: String, language: String, dark: Bool) -> [ColorRun]? {
        guard let engine = engine(dark: dark), let highlighted = engine.highlight(code, as: language) else { return nil }
        // Ranges are applied to the original text, so the highlighted copy must be the same text.
        guard highlighted.string == code else { return nil }
        var runs: [ColorRun] = []
        highlighted.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: highlighted.length)) { value, range, _ in
            guard let color = value as? PlatformColor, let run = Self.run(color, range: range) else { return }
            runs.append(run)
        }
        return runs
    }

    /// The color as sRGB components. Nil when it cannot be expressed in that space.
    private static func run(_ color: PlatformColor, range: NSRange) -> ColorRun? {
        #if canImport(AppKit)
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        return ColorRun(range: range, red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
        #else
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
        return ColorRun(range: range, red: red, green: green, blue: blue)
        #endif
    }

    private func engine(dark: Bool) -> Highlightr? {
        if let engine = engines[dark] { return engine }
        guard let engine = Highlightr(), engine.setTheme(to: dark ? "atom-one-dark" : "atom-one-light") else { return nil }
        engines[dark] = engine
        return engine
    }
}
