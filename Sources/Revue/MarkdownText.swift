import SwiftUI

/// Text written in Markdown on GitHub: descriptions, comments, reviews.
/// Shown as plain text for now; a real renderer replaces the body of this one view.
struct MarkdownText: View {
    let text: String

    var body: some View {
        Text(text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
