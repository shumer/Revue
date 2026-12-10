import MarkdownUI
import SwiftUI

/// Text written in Markdown on GitHub: descriptions, comments, reviews.
/// The only view that knows which renderer is used.
struct MarkdownText: View {
    let text: String

    /// GitHub's theme with smaller headings: a heading inside a comment must not outweigh the title of the screen.
    private static let theme = Theme.gitHub
        .text { BackgroundColor(nil) }
        .heading1 { heading($0, size: 1.35) }
        .heading2 { heading($0, size: 1.2) }
        .heading3 { heading($0, size: 1.05) }

    private static func heading(_ configuration: BlockConfiguration, size: Double) -> some View {
        configuration.label
            .markdownMargin(top: 16, bottom: 8)
            .markdownTextStyle {
                FontWeight(.semibold)
                FontSize(.em(size))
            }
    }

    var body: some View {
        Markdown(text)
            .markdownTheme(Self.theme)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
