import MarkdownUI
import SwiftUI

/// Text written in Markdown on GitHub: descriptions, comments, reviews.
/// The only view that knows which renderer is used.
struct MarkdownText: View {
    let text: String

    var body: some View {
        Markdown(text)
            .markdownTheme(.gitHub.text { BackgroundColor(nil) })
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
