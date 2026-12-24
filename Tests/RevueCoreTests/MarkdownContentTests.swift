import Testing
@testable import RevueCore

@Suite struct MarkdownContentTests {
    @Test func plainMarkdownIsOneBlockAsWritten() {
        #expect(MarkdownContent.blocks("## Title\n\nText with `code` and a < b.") == [.text("## Title\n\nText with `code` and a < b.")])
        #expect(MarkdownContent.blocks("").isEmpty)
        #expect(MarkdownContent.blocks("  \n <!-- only a note --> \n").isEmpty)
    }

    @Test func aBotReviewLosesItsMarkupAndKeepsItsWords() {
        let review = """
        <!-- ccr-overview-v2 -->
        ### Changes recommended
        The alias check can fail.

        <details open>
        <summary><strong>2 open issues</strong></summary>

        - <picture><source media="(prefers-color-scheme: dark)" srcset="https://x/high-dark.svg"><img src="https://x/high.png" alt="High severity" width="62"></picture> [Check revisions](https://github.com/o/r/pull/1#discussion_r1) · New
        </details>

        <details>
        <summary>1 resolved</summary>
        Done.
        </details>

        <sub>Review effort: Lite</sub>
        """
        #expect(MarkdownContent.blocks(review) == [
            .text("### Changes recommended\nThe alias check can fail."),
            .details(summary: "2 open issues", body: "- `High severity` [Check revisions](https://github.com/o/r/pull/1#discussion_r1) · New", isOpen: true),
            .details(summary: "1 resolved", body: "Done.", isOpen: false),
            .text("Review effort: Lite")
        ])
    }

    @Test func inlineHTMLBecomesMarkdown() {
        #expect(MarkdownContent.inline("<b>Bold</b> and <em>soft</em><br/>next <code>x</code>") == "**Bold** and *soft*\nnext `x`")
        #expect(MarkdownContent.inline(#"See <a href="https://e.com/a" target="_blank">the page</a>."#) == "See [the page](https://e.com/a).")
        #expect(MarkdownContent.inline(#"<img width="10" src="https://e.com/i.png" alt="Shot">"#) == "![Shot](https://e.com/i.png)")
        #expect(MarkdownContent.inline(#"<img alt="Only words">"#) == "Only words")
        #expect(MarkdownContent.inline("<picture><source srcset=\"a\"></picture>rest") == "rest")
        // A tag with no Markdown form is left for the reader to see.
        #expect(MarkdownContent.inline("<table><tr><td>1</td></tr></table>") == "<table><tr><td>1</td></tr></table>")
    }

    @Test func codeIsNotTouched() {
        let text = "Use `<details>` like this:\n\n```html\n<details><summary>S</summary><b>x</b></details>\n<!-- kept -->\n```\n\n<b>after</b>"
        #expect(MarkdownContent.blocks(text) == [
            .text("Use `<details>` like this:\n\n```html\n<details><summary>S</summary><b>x</b></details>\n<!-- kept -->\n```\n\n**after**")
        ])
    }

    @Test func aSectionWithoutSummaryOrEndStillShowsItsText() {
        #expect(MarkdownContent.blocks("<details>Inside</details>") == [.details(summary: "Details", body: "Inside", isOpen: false)])
        // An unclosed section is not a section; its words stay and its tags go.
        #expect(MarkdownContent.blocks("<details><summary>S</summary>Text") == [.text("SText")])
    }
}
