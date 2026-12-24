import Foundation

/// Text from GitHub made ready for the Markdown renderer, which shows HTML as it is written.
/// GitHub lets HTML into Markdown, and bots lean on it: folded sections, badges as pictures, small print.
public enum MarkdownContent {
    public enum Block: Equatable, Sendable {
        case text(String)
        /// A `<details>` section: its summary, what it holds, and whether it starts unfolded.
        case details(summary: String, body: String, isOpen: Bool)
    }

    /// The text as blocks in order: plain Markdown and the sections that fold.
    public static func blocks(_ text: String) -> [Block] {
        var (source, kept) = protectingCode(text)
        source = source.replacing(/(?s)<!--.*?-->/, with: "")
        var blocks: [Block] = []
        func add(_ piece: Substring) {
            let cleaned = restoring(inline(String(piece)), kept).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { blocks.append(.text(cleaned)) }
        }
        var rest = source[...]
        while let match = rest.firstMatch(of: /(?s)<details(\s[^>]*)?>(.*?)<\/details>/) {
            add(rest[..<match.range.lowerBound])
            var body = match.2
            var summary = "Details"
            if let found = body.firstMatch(of: /(?s)<summary[^>]*>(.*?)<\/summary>/) {
                summary = restoring(String(found.1).replacing(/<[^>]+>/, with: ""), kept).trimmingCharacters(in: .whitespacesAndNewlines)
                body = body[..<found.range.lowerBound] + body[found.range.upperBound...]
            }
            let content = restoring(inline(String(body)), kept).trimmingCharacters(in: .whitespacesAndNewlines)
            blocks.append(.details(summary: summary, body: content, isOpen: match.1?.contains("open") == true))
            rest = rest[match.range.upperBound...]
        }
        add(rest)
        return blocks
    }

    /// The HTML that has a plain Markdown form turned into it. Tags without one stay as written.
    static func inline(_ text: String) -> String {
        var text = text
        // A badge drawn as a picture is read by its caption; the picture itself is a set of addresses.
        text = text.replacing(/(?s)<picture[^>]*>(.*?)<\/picture>/) { match in
            match.1.firstMatch(of: /alt="([^"]*)"/).map { "`\($0.1)`" } ?? ""
        }
        text = text.replacing(/<img\s[^>]*>/) { match in
            let alt = match.0.firstMatch(of: /alt="([^"]*)"/).map { String($0.1) } ?? ""
            guard let source = match.0.firstMatch(of: /src="([^"]*)"/) else { return alt }
            return "![\(alt)](\(source.1))"
        }
        text = text.replacing(/(?s)<a\s[^>]*href="([^"]*)"[^>]*>(.*?)<\/a>/) { "[\($0.2)](\($0.1))" }
        text = text.replacing(/<\/?(strong|b)>/, with: "**")
        text = text.replacing(/<\/?(em|i)>/, with: "*")
        text = text.replacing(/<\/?code>/, with: "`")
        text = text.replacing(/<br\s*\/?>/, with: "\n")
        text = text.replacing(/<\/?p>/, with: "\n\n")
        text = text.replacing(/<\/?(sub|sup|summary|details)[^>]*>/, with: "")
        return text
    }

    /// Code is shown as written, HTML included, so it is taken out before the text is changed.
    private static func protectingCode(_ text: String) -> (String, [String]) {
        var kept: [String] = []
        let marked = text.replacing(/(?s)```.*?```|`[^`\n]+`/) { match in
            kept.append(String(match.0))
            return "\u{1}\(kept.count - 1)\u{1}"
        }
        return (marked, kept)
    }

    private static func restoring(_ text: String, _ kept: [String]) -> String {
        text.replacing(/\x{1}(\d+)\x{1}/) { match in
            Int(match.1).flatMap { kept.indices.contains($0) ? kept[$0] : nil } ?? ""
        }
    }
}
