import AppKit
import CodeHighlight
import RevueCore
import SwiftUI

/// A read-only code view with line numbers. AppKit, because SwiftUI text is too slow for large files.
struct CodeTextView: NSViewRepresentable {
    let text: String
    /// The highlight.js language, or nil to show plain text.
    var language: String?
    var font: CodeFont
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> CodeContainerView {
        CodeContainerView()
    }

    func updateNSView(_ container: CodeContainerView, context: Context) {
        let textView = container.textView
        let coordinator = context.coordinator
        let dark = colorScheme == .dark
        if coordinator.font != font {
            coordinator.font = font
            textView.font = font.nsFont
            container.gutter.font = .monospacedDigitSystemFont(ofSize: font.size - 1, weight: .regular)
        }
        if coordinator.shownText != text {
            coordinator.shownText = text
            coordinator.highlighted = nil
            textView.string = text
            container.gutter.textDidChange()
            container.scrollToStart()
        }
        let wanted = Coordinator.Highlight(language: language, dark: dark)
        guard coordinator.highlighted != wanted else { return }
        coordinator.highlighted = wanted
        coordinator.highlight(text, in: textView, as: wanted)
    }

    /// Take the offered size. Otherwise a long line makes the view wider than its pane and clips both edges.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CodeContainerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 480, height: 320))
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        struct Highlight: Equatable {
            let language: String?
            let dark: Bool
        }

        var shownText: String?
        var highlighted: Highlight?
        var font: CodeFont?

        func highlight(_ text: String, in textView: NSTextView, as highlight: Highlight) {
            guard let storage = textView.textStorage else { return }
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: storage.length))
            guard let language = highlight.language, storage.length <= CodeLanguage.highlightLimit else { return }
            Task {
                let runs = await SyntaxHighlighter.shared.colorRuns(for: text, language: language, dark: highlight.dark)
                // The file or the appearance changed while the colors were being computed.
                guard let runs, shownText == text, highlighted == highlight, storage.length == (text as NSString).length else { return }
                storage.beginEditing()
                for run in runs {
                    let color = NSColor(srgbRed: run.red, green: run.green, blue: run.blue, alpha: 1)
                    storage.addAttribute(.foregroundColor, value: color, range: run.range)
                }
                storage.endEditing()
            }
        }
    }
}

/// The text view with its line number gutter beside it. The gutter is a sibling view, not an NSRulerView:
/// a ruler lives inside the scroll view's content insets and shifts the text under itself.
final class CodeContainerView: NSView {
    let textView = NSTextView(usingTextLayoutManager: false)
    let scrollView = NSScrollView()
    let gutter: LineNumberGutter

    override var isFlipped: Bool { true }

    init() {
        gutter = LineNumberGutter(textView: textView)
        super.init(frame: .zero)

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textColor = .labelColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // Lines never wrap, so a line number always matches one visual line.
        let unlimited = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = .zero
        textView.maxSize = unlimited
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = unlimited

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewDidScroll), name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        addSubview(scrollView)
        addSubview(gutter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CodeContainerView is created in code only.")
    }

    override func layout() {
        super.layout()
        let gutterWidth = gutter.width
        gutter.frame = NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        scrollView.frame = NSRect(x: gutterWidth, y: 0, width: max(0, bounds.width - gutterWidth), height: bounds.height)
    }

    func scrollToStart() {
        needsLayout = true
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @objc private func viewDidScroll() {
        gutter.needsDisplay = true
    }
}

final class LineNumberGutter: NSView {
    private weak var textView: NSTextView?
    /// UTF-16 offsets where each line starts.
    private var lineStarts: [Int] = [0]
    /// One point smaller than the code beside it.
    var font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular) {
        didSet { textDidChange() }
    }
    private(set) var width: CGFloat = 40

    override var isFlipped: Bool { true }

    init(textView: NSTextView) {
        self.textView = textView
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LineNumberGutter is created in code only.")
    }

    func textDidChange() {
        let string = (textView?.string ?? "") as NSString
        var starts = [0]
        var index = 0
        while index < string.length {
            let range = string.lineRange(for: NSRange(location: index, length: 0))
            index = NSMaxRange(range)
            // A final newline does not start a line worth numbering.
            if index < string.length { starts.append(index) }
        }
        lineStarts = starts
        let digits = max(3, String(starts.count).count)
        width = ceil(("8" as NSString).size(withAttributes: [.font: font]).width * CGFloat(digits)) + 18
        superview?.needsLayout = true
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        let length = (textView.string as NSString).length
        guard length > 0 else { return }
        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
        let visibleCharacters = layoutManager.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]

        // Binary search for the last line that starts at or before the visible range.
        var low = 0, high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= visibleCharacters.location { low = middle } else { high = middle - 1 }
        }
        var line = low
        while line < lineStarts.count, lineStarts[line] <= NSMaxRange(visibleCharacters), lineStarts[line] < length {
            let glyph = layoutManager.glyphIndexForCharacter(at: lineStarts[line])
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let origin = convert(NSPoint(x: 0, y: fragment.minY + textView.textContainerInset.height), from: textView)
            let label = String(line + 1) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: bounds.maxX - 9 - size.width, y: origin.y + (fragment.height - size.height) / 2), withAttributes: attributes)
            line += 1
        }
    }
}
