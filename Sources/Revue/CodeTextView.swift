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
    /// What each row of the text is, for a log: errors and warnings get a tint, headings can be clicked.
    /// Empty for code.
    var rowMarks: [JobLog.Mark] = []
    /// The row to bring into view.
    var focus: RowFocus?
    /// Called with the row of a heading that was clicked.
    var onHeadingClick: ((Int) -> Void)?
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> CodeContainerView {
        CodeContainerView()
    }

    func updateNSView(_ container: CodeContainerView, context: Context) {
        let textView = container.textView
        let coordinator = context.coordinator
        let dark = colorScheme == .dark
        // Setting the font of the view resets the font of every row, a heading included.
        var restyle = coordinator.rowMarks != rowMarks || coordinator.font != font
        if coordinator.font != font {
            coordinator.font = font
            textView.font = font.nsFont
            container.gutter.font = .monospacedDigitSystemFont(ofSize: font.size - 1, weight: .regular)
        }
        textView.onHeadingClick = onHeadingClick
        if coordinator.shownText != text {
            // A log whose group was folded is the same log: it stays where it was scrolled to.
            let place = coordinator.shownText != nil && !rowMarks.isEmpty ? container.scrollView.contentView.bounds.origin : nil
            coordinator.shownText = text
            coordinator.highlighted = nil
            textView.string = text
            container.gutter.textDidChange()
            if let place { container.scroll(to: place) } else { container.scrollToStart() }
            restyle = true
        }
        let wanted = Coordinator.Highlight(language: language, dark: dark)
        if coordinator.highlighted != wanted {
            coordinator.highlighted = wanted
            coordinator.highlight(text, in: textView, as: wanted)
            restyle = true
        }
        if restyle {
            coordinator.rowMarks = rowMarks
            textView.style(rows: rowMarks, font: font.nsFont)
        }
        if let focus, coordinator.focus != focus {
            coordinator.focus = focus
            container.scroll(toRow: focus.row)
        }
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
        var rowMarks: [JobLog.Mark] = []
        var focus: RowFocus?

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
    let textView = CodeTextArea(usingTextLayoutManager: false)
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

    func scroll(to point: NSPoint) {
        needsLayout = true
        scrollView.contentView.scroll(to: scrollView.contentView.constrainBoundsRect(NSRect(origin: point, size: scrollView.contentView.bounds.size)).origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Puts a row a little below the top edge, so that what led to it is in view too.
    func scroll(toRow row: Int) {
        guard let rect = textView.rect(ofRow: row) else { return }
        scroll(to: NSPoint(x: 0, y: rect.minY - rect.height * 4))
    }

    @objc private func viewDidScroll() {
        gutter.needsDisplay = true
    }
}

/// The text view of the code, which also knows the rows of a log: it tints the lines the runner marked and
/// takes a click on the heading of a group.
final class CodeTextArea: NSTextView {
    var onHeadingClick: ((Int) -> Void)?
    private var marks: [JobLog.Mark] = []
    /// UTF-16 offsets where each row starts.
    private var rowStarts: [Int] = []

    func style(rows marks: [JobLog.Mark], font: NSFont) {
        self.marks = marks
        rowStarts = []
        needsDisplay = true
        guard !marks.isEmpty, let storage = textStorage else { return }
        let string = storage.string as NSString
        var index = 0
        while index < string.length, rowStarts.count < marks.count {
            rowStarts.append(index)
            index = NSMaxRange(string.lineRange(for: NSRange(location: index, length: 0)))
        }
        storage.beginEditing()
        for (row, mark) in marks.enumerated() where row < rowStarts.count {
            let range = string.lineRange(for: NSRange(location: rowStarts[row], length: 0))
            switch mark {
            case .group:
                storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .semibold), range: range)
            case .debug:
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range)
            case .notice:
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: range)
            case .plain, .error, .warning, .command:
                break
            }
        }
        storage.endEditing()
    }

    /// Where a row is drawn, in the coordinates of the view. Nil for a row the text does not have.
    func rect(ofRow row: Int) -> NSRect? {
        guard rowStarts.indices.contains(row), let layoutManager, let textContainer else { return nil }
        layoutManager.ensureLayout(for: textContainer)
        let glyph = layoutManager.glyphIndexForCharacter(at: rowStarts[row])
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).offsetBy(dx: 0, dy: textContainerOrigin.y)
    }

    private func row(at point: NSPoint) -> Int? {
        guard !rowStarts.isEmpty, let layoutManager, let textContainer else { return nil }
        let inContainer = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: inContainer, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        guard layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).contains(NSPoint(x: 1, y: inContainer.y)) else { return nil }
        return row(ofCharacter: layoutManager.characterIndexForGlyph(at: glyph))
    }

    /// The last row that starts at or before the character.
    private func row(ofCharacter character: Int) -> Int {
        var low = 0, high = rowStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if rowStarts[middle] <= character { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// A click on a heading folds its group and starts no selection; anywhere else text is selected as usual.
    override func mouseDown(with event: NSEvent) {
        if let row = row(at: convert(event.locationInWindow, from: nil)), marks.indices.contains(row), marks[row] == .group {
            onHeadingClick?(row)
            return
        }
        super.mouseDown(with: event)
    }

    /// The tint runs the whole width of the view, not only under the characters.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard !rowStarts.isEmpty, let layoutManager, let textContainer else { return }
        let inContainer = rect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let glyphs = layoutManager.glyphRange(forBoundingRect: inContainer, in: textContainer)
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var row = row(ofCharacter: characters.location)
        while row < rowStarts.count, rowStarts[row] <= NSMaxRange(characters) {
            defer { row += 1 }
            let tint: NSColor
            switch marks[row] {
            case .error: tint = .systemRed.withAlphaComponent(0.16)
            case .warning: tint = .systemYellow.withAlphaComponent(0.2)
            case .group: tint = .labelColor.withAlphaComponent(0.05)
            default: continue
            }
            guard rowStarts[row] < (string as NSString).length else { continue }
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: rowStarts[row]), effectiveRange: nil)
            tint.setFill()
            NSRect(x: bounds.minX, y: fragment.minY + textContainerOrigin.y, width: bounds.width, height: fragment.height).fill(using: .sourceOver)
        }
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
