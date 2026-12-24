import MarkdownUI
import RevueCore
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
        // The renderer shows HTML as text, so what GitHub allows of it is turned into Markdown first.
        let blocks = MarkdownContent.blocks(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks.indices, id: \.self) { index in
                switch blocks[index] {
                case .text(let text):
                    Self.markdown(text)
                case .details(let summary, let body, let isOpen):
                    FoldedSection(summary: summary, text: body, isOpen: isOpen)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    fileprivate static func markdown(_ text: String) -> some View {
        Markdown(text)
            .markdownTheme(theme)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A `<details>` section: its summary, and its text once it is unfolded.
private struct FoldedSection: View {
    let summary: String
    let text: String
    @ViewState private var isOpen: Bool

    init(summary: String, text: String, isOpen: Bool) {
        self.summary = summary
        self.text = text
        _isOpen = ViewState(initialValue: isOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                isOpen.toggle()
            } label: {
                Label(summary, systemImage: isOpen ? "chevron.down" : "chevron.right")
                    .fontWeight(.semibold)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen, !text.isEmpty {
                MarkdownText.markdown(text)
                    .padding(.leading, 18)
            }
        }
    }
}
