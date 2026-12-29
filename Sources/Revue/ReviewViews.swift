import AppKit
import CodeHighlight
import GitHubAPI
import RevueCore
import SwiftUI

/// The "Files changed" tab: the files of a pull request, the diff of one, and the review being written.
struct FilesChangedView: View {
    let store: ReviewStore
    let pullRequest: PullRequest
    /// Owned by the pull request screen, whose toolbar holds the "Finish review" button.
    @Binding var isFinishing: Bool
    /// Called after GitHub accepted a review, so the conversation can pick it up.
    let onSubmitted: () async -> Void

    var body: some View {
        Group {
            switch store.files {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                ErrorStateView(error: error) { await store.loadFiles() }
            case .loaded(let files):
                VStack(spacing: 0) {
                    // The bar is there only when it has something to say; the diff gets the room otherwise.
                    if store.filesTruncated || store.threads.error != nil {
                        bar(files)
                        Divider()
                    }
                    ChangedFilesView(files: files, review: store)
                }
            }
        }
        .task {
            // The threads are loaded by the pull request screen, which shows them in the conversation too.
            if store.files.value == nil { await store.loadFiles() }
        }
        .sheet(isPresented: $isFinishing) {
            ReviewSheet(store: store, commitID: pullRequest.head.sha, onSubmitted: onSubmitted)
        }
        .alert("GitHub did not accept the change", isPresented: Binding(
            get: { store.actionError != nil && !isFinishing },
            set: { if !$0 { store.actionError = nil } }
        )) {
            Button("OK") { store.actionError = nil }
        } message: {
            Text(store.actionError.map(ErrorText.describe) ?? "")
        }
    }

    private func bar(_ files: [ReviewFile]) -> some View {
        HStack(spacing: 12) {
            if store.filesTruncated {
                Text("First \(files.count) files, the rest are on GitHub").foregroundStyle(.secondary)
            }
            ThreadsProblem(store: store)
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// Says that the threads on lines did not load, and offers to try again. Nothing when they did.
struct ThreadsProblem: View {
    let store: ReviewStore

    var body: some View {
        if let error = store.threads.error {
            Label("Comments on lines could not be loaded: \(ErrorText.describe(error))", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Color.caution)
                .lineLimit(1)
            Button("Try again") { Task { await store.loadThreads() } }
                .buttonStyle(.link)
        }
    }
}

/// The changed files on the left and the diff of the selected one on the right.
/// With a review store the diff takes comments; without one (a commit) it is read-only.
struct ChangedFilesView: View {
    let files: [ReviewFile]
    let review: ReviewStore?

    @ViewState private var selected: String?

    var body: some View {
        HSplitView {
            List(files, selection: Binding(get: { selected ?? files.first?.id }, set: { selected = $0 })) { file in
                HStack(spacing: 6) {
                    // The name is what is looked for, so it stays whole; the folder gives way.
                    let path = file.file.filename as NSString
                    Text(path.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    Text(path.deletingLastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: 4)
                    let open = review?.threadCount(in: file.id) ?? 0
                    if open > 0 {
                        Label("\(open)", systemImage: "bubble.left")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .layoutPriority(2)
                            .help("Unresolved threads")
                    }
                    // The numbers never wrap or give way; the name is cut in the middle when the list is narrow.
                    Group {
                        Text(verbatim: "+\(file.file.additions)").foregroundStyle(Color.added)
                        Text(verbatim: "-\(file.file.deletions)").foregroundStyle(Color.removed)
                    }
                    .font(.caption.monospacedDigit())
                    .fixedSize()
                    .layoutPriority(2)
                }
                .help(file.file.filename)
                .tag(file.id)
            }
            .frame(minWidth: 240, idealWidth: 320, maxWidth: 520)
            Group {
                if let file = files.first(where: { $0.id == selected }) ?? files.first {
                    DiffView(file: file, store: review)
                        .id(file.id)
                } else {
                    ContentUnavailableView("No changed files", systemImage: "doc")
                }
            }
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
        }
    }
}

/// The unified diff of one file with its threads and pending comments between the lines.
struct DiffView: View {
    let file: ReviewFile
    /// Nil for a diff that takes no comments.
    let store: ReviewStore?

    @ViewState private var composingAt: DiffAnchor?
    @ViewState private var colored: [Int: AttributedString] = [:]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                if file.lines.isEmpty {
                    Text("GitHub sent no diff for this file. It is binary, only renamed, or the change is too large.")
                        .foregroundStyle(.secondary)
                        .padding(16)
                }
                ForEach(file.lines) { line in
                    DiffLineRow(line: line, text: colored[line.id], canComment: store != nil && line.anchor != nil) {
                        composingAt = line.anchor
                    }
                    if let store, let anchor = line.anchor {
                        attachments(at: anchor, store: store)
                    }
                }
                if let store, case let detached = store.detachedThreads(in: file), !detached.isEmpty {
                    Text("Threads on lines that are no longer in this diff")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 16)
                    ForEach(detached) { ThreadView(thread: $0, store: store).padding(.horizontal, 12).padding(.vertical, 4) }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: colorScheme) {
            colored = await CodeLineHighlighter.lines(of: file, dark: colorScheme == .dark)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.file.filename)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                if let previous = file.file.previousFilename {
                    Text("Renamed from \(previous)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(file.file.status.capitalized).font(.caption).foregroundStyle(.secondary)
            if let url = file.file.blobUrl {
                Button("Open on GitHub", systemImage: "arrow.up.right.square") { openURL(url) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Open this file on GitHub")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder
    private func attachments(at anchor: DiffAnchor, store: ReviewStore) -> some View {
        let threads = store.threads(at: anchor, in: file.id)
        let pending = store.pending(at: anchor, in: file.id)
        if !threads.isEmpty || !pending.isEmpty || composingAt == anchor {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(threads) { ThreadView(thread: $0, store: store) }
                ForEach(pending) { comment in
                    CommentCard(author: nil, action: "pending, sent with your review", date: nil, text: comment.body, tint: .caution) {
                        Button("Delete", role: .destructive) { store.removePending(comment.id) }
                            .buttonStyle(.link)
                    }
                }
                if composingAt == anchor {
                    CommentComposer(prompt: "Comment on this line", action: "Add to review") { text in
                        store.addPending(text, at: anchor, in: file.id)
                        composingAt = nil
                        return true
                    } cancel: {
                        composingAt = nil
                    }
                }
            }
            .padding(.leading, DiffLineRow.gutter)
            .padding(.trailing, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: 900, alignment: .leading)
        }
    }
}

struct DiffLineRow: View {
    @Environment(SettingsStore.self) private var settings
    let line: DiffLine
    let text: AttributedString?
    let canComment: Bool
    let comment: () -> Void

    @ViewState private var isHovered = false

    /// Both line numbers and the marker column: where the code starts, and where a thread under a line starts.
    static let gutter: CGFloat = numberWidth * 2 + markerWidth
    private static let numberWidth: CGFloat = 44
    private static let markerWidth: CGFloat = 22

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            number(line.oldNumber)
            number(line.newNumber)
            ZStack {
                Text(verbatim: marker)
                    .foregroundStyle(.secondary)
                    .opacity(canComment && isHovered ? 0 : 1)
                if canComment {
                    // In the marker column, so it never covers a line number.
                    Button("Comment on this line", systemImage: "plus.bubble.fill", action: comment)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tint)
                        .help("Comment on this line")
                        // Shown on hover only, but always there, so VoiceOver and keyboard users can reach it.
                        .opacity(isHovered ? 1 : 0.001)
                }
            }
            .frame(width: Self.markerWidth)
            // The indentation is its own column, so a wrapped line continues under its code
            // instead of at the margin, where it would read as a line of its own.
            if line.kind != .hunk, line.indentation > 0 {
                Text(verbatim: String(line.text.prefix(line.indentation)))
                    .fixedSize()
            }
            code
                .foregroundStyle(line.kind == .hunk ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(settings.codeFont.font)
        .padding(.vertical, 1)
        .background(background)
        .onHover { isHovered = $0 }
    }

    /// The line without its indentation, which has a column of its own.
    private var code: Text {
        let skipped = line.kind == .hunk ? 0 : line.indentation
        guard let text else { return Text(verbatim: String(line.text.dropFirst(skipped))) }
        // The colours were computed for the whole line, so the same number of characters is cut from it.
        guard skipped > 0, text.characters.count >= skipped else { return Text(text) }
        return Text(AttributedString(text[text.index(text.startIndex, offsetByCharacters: skipped)...]))
    }

    private func number(_ value: Int?) -> some View {
        Text(verbatim: value.map(String.init) ?? "")
            .frame(width: Self.numberWidth, alignment: .trailing)
            .foregroundStyle(.secondary)
    }

    private var marker: String {
        switch line.kind {
        case .addition: "+"
        case .deletion: "-"
        case .context, .hunk: ""
        }
    }

    private var background: Color {
        switch line.kind {
        case .addition: .green.opacity(0.16)
        case .deletion: .red.opacity(0.16)
        case .hunk: .blue.opacity(0.08)
        case .context: .clear
        }
    }
}

/// One review thread: its comments, a reply field and the resolve control.
struct ThreadView: View {
    let thread: ReviewThread
    let store: ReviewStore
    /// In the conversation the thread stands away from its line, so it names the file and shows the code.
    var showsPlace = false

    @ViewState private var isExpanded: Bool?
    @ViewState private var isReplying = false

    var body: some View {
        // A resolved thread starts folded, as on GitHub.
        let expanded = isExpanded ?? !thread.isResolved
        VStack(alignment: .leading, spacing: 8) {
            if showsPlace {
                Text(verbatim: thread.line.map { "\(thread.path):\($0)" } ?? thread.path)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                if thread.isResolved {
                    Label("Resolved", systemImage: "checkmark.circle").foregroundStyle(Color.added)
                }
                if thread.isOutdated {
                    Label("Outdated", systemImage: "clock.arrow.circlepath").foregroundStyle(Color.caution)
                        .help("The code under this thread has changed since it was written")
                }
                if !expanded {
                    Text("\(thread.replies.first?.author?.login ?? "ghost"), \(thread.replies.count) comments")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if thread.isResolved || thread.isOutdated {
                    Button(expanded ? "Hide" : "Show") { isExpanded = !expanded }
                        .buttonStyle(.link)
                }
            }
            .font(.callout)
            if expanded {
                if showsPlace, let hunk = thread.replies.first?.diffHunk {
                    VStack(spacing: 0) {
                        ForEach(DiffParser.tail(ofHunk: hunk)) { line in
                            DiffLineRow(line: line, text: nil, canComment: false) {}
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                ForEach(thread.replies) { comment in
                    CommentCard(author: comment.author, action: "commented", date: comment.createdAt, text: comment.body, tint: nil,
                                edit: comment.commentID.map { id in
                                    .init(save: { await store.edit(id, text: $0) }, delete: { await store.delete(id) })
                                })
                }
                if isReplying {
                    CommentComposer(prompt: "Reply", action: "Send reply") { text in
                        let sent = await store.reply(text, to: thread)
                        if sent { isReplying = false }
                        return sent
                    } cancel: {
                        isReplying = false
                    }
                } else {
                    HStack(spacing: 12) {
                        Button("Reply...") { isReplying = true }
                        if thread.isResolved, thread.viewerCanUnresolve {
                            Button("Unresolve thread") { Task { await store.setResolved(false, thread: thread) } }
                        } else if !thread.isResolved, thread.viewerCanResolve {
                            Button("Resolve thread") { Task { await store.setResolved(true, thread: thread) } }
                        }
                    }
                    .controlSize(.small)
                    .disabled(store.isSending)
                }
            }
        }
        .padding(8)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }
}

/// A text field with a button that names what happens to the text. Used for comments, replies and changing them.
struct CommentComposer: View {
    let prompt: LocalizedStringKey
    let action: LocalizedStringKey
    /// Returns false when the text was not accepted, so it stays in the field.
    let submit: (String) async -> Bool
    /// Nil for a field that is always there, like the one under a conversation: it has no Cancel
    /// and does not take the keyboard when it appears.
    let cancel: (() -> Void)?
    /// A long text that is being changed needs more room than a new one.
    private let height: ClosedRange<CGFloat>

    @ViewState private var text: String
    @ViewState private var isBusy = false
    @FocusState private var isFocused: Bool
    @ViewState private var selection: TextSelection?
    /// The row of the suggestions the keyboard is on.
    @ViewState private var highlighted = 0
    /// The text for which Escape put the suggestions away; they come back with the next keystroke.
    @ViewState private var dismissedText: String?
    /// Where the "@" being completed stands in the field, from its top left. Nil when AppKit cannot say.
    @ViewState private var anchor: CGRect?
    @ViewState private var editorSize = CGSize.zero
    @ViewState private var listHeight: CGFloat = 0
    /// The pull request the comment belongs to, for the people an "@" can name. Absent outside one.
    @Environment(PullRequestStore.self) private var pullRequest: PullRequestStore?

    init(prompt: LocalizedStringKey, action: LocalizedStringKey, initialText: String = "",
         submit: @escaping (String) async -> Bool, cancel: (() -> Void)?) {
        self.prompt = prompt
        self.action = action
        self.submit = submit
        self.cancel = cancel
        height = initialText.count > 200 ? 220...400 : 70...160
        _text = ViewState(initialValue: initialText)
    }

    /// The login being typed at the caret.
    private var mention: Mention.Query? {
        guard isFocused, text != dismissedText, case .selection(let range)? = selection?.indices, range.isEmpty else { return nil }
        return Mention.query(in: text, caret: range.lowerBound)
    }

    private var suggestions: [Owner] {
        guard let mention, let pullRequest else { return [] }
        return Mention.suggestions(for: mention.typed, among: pullRequest.mentionPeople)
    }

    private func pick(_ person: Owner) {
        guard let mention else { return }
        let result = Mention.insert(person.login, in: text, replacing: mention.range)
        text = result.text
        selection = TextSelection(insertionPoint: result.text.index(result.text.startIndex, offsetBy: result.caret, limitedBy: result.text.endIndex) ?? result.text.endIndex)
    }

    /// Moves through the suggestions or takes one. Ignored, so the key does its usual work, when none are shown.
    private func key(_ action: (_ people: [Owner], _ row: Int) -> Void) -> KeyPress.Result {
        let people = suggestions
        guard !people.isEmpty else { return .ignored }
        action(people, min(highlighted, people.count - 1))
        return .handled
    }

    /// The suggestions hang right under the line of the "@", like a completion list, and not under the
    /// whole field, which is mostly empty lines.
    private var listOrigin: CGPoint {
        guard let anchor else { return CGPoint(x: 0, y: editorSize.height + 6) }
        let x = min(max(anchor.minX - 8, 0), max(editorSize.width - MentionSuggestions.width, 0))
        return CGPoint(x: x, y: anchor.maxY + 4)
    }

    /// How far the list reaches under the field. That much room is kept, so the list covers nothing
    /// below and the page can scroll to it.
    private var listOverhang: CGFloat { max(listOrigin.y + listHeight - editorSize.height, 0) }

    var body: some View {
        let people = suggestions
        VStack(alignment: .trailing, spacing: 6) {
            BorderedTextEditor(text: $text, selection: $selection, label: prompt, minHeight: height.lowerBound, maxHeight: height.upperBound)
                .focused($isFocused)
                .onKeyPress(.downArrow) { key { people, row in highlighted = (row + 1) % people.count } }
                .onKeyPress(.upArrow) { key { people, row in highlighted = (row + people.count - 1) % people.count } }
                .onKeyPress(.return) { key { people, row in pick(people[row]) } }
                .onKeyPress(.tab) { key { people, row in pick(people[row]) } }
                .onKeyPress(.escape) { key { _, _ in dismissedText = text } }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { editorSize = $0 }
                .overlay(alignment: .topLeading) {
                    if !people.isEmpty {
                        MentionSuggestions(people: people, highlighted: min(highlighted, people.count - 1), pick: pick)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                            .offset(x: listOrigin.x, y: listOrigin.y)
                    }
                }
                .zIndex(1)
            if !people.isEmpty {
                Color.clear.frame(height: listOverhang)
            }
            HStack {
                Text(prompt).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let cancel { Button("Cancel", action: cancel) }
                Button(action) {
                    isBusy = true
                    Task {
                        if await submit(text) { text = "" }
                        isBusy = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Command-Return")
                .disabled(isBusy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.small)
        }
        .onAppear { if cancel != nil { isFocused = true } }
        .onExitCommand(perform: cancel)
        .onChange(of: mention?.typed) { highlighted = 0 }
        .onChange(of: mention) {
            anchor = mention.flatMap { FocusedText.rect(of: NSRange($0.range, in: text)) }
        }
        .onChange(of: people.isEmpty ? 0 : listOverhang) { _, overhang in
            guard overhang > 0 else { return }
            // After the room under the field is laid out, or there is nothing to scroll to yet.
            Task {
                try? await Task.sleep(for: .milliseconds(60)) // Cancelled only with the view, when no scroll is due.
                FocusedText.reveal(below: overhang)
            }
        }
        // The people of the repository are fetched when the first "@" is typed. If that fails the people
        // of the pull request are still offered, and the reviewer picker shows the error.
        .task(id: mention != nil) { if mention != nil { await pullRequest?.loadReviewerCandidates() } }
    }
}

/// The people an "@" being typed can become, right under the field. Not a popover: that would take
/// the keyboard from the text.
private struct MentionSuggestions: View {
    let people: [Owner]
    let highlighted: Int
    let pick: (Owner) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(people.enumerated()), id: \.element.login) { row, person in
                Button { pick(person) } label: {
                    HStack(spacing: 6) {
                        AvatarView(url: person.avatarUrl, size: 18)
                        Text(person.login).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(row == highlighted ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            Text("Up and Down to choose, Return to mention, Escape to close")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.top, 4)
        }
        .padding(4)
        .frame(width: Self.width, alignment: .leading)
        .cardStyle()
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }

    static let width: CGFloat = 320
}

/// The text view that has the keyboard. SwiftUI's editor does not say where its text stands; AppKit does.
@MainActor
enum FocusedText {
    private static var textView: NSTextView? {
        let windows = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 } + NSApp.windows
        return windows.lazy.compactMap { $0.firstResponder as? NSTextView }.first
    }

    /// Where these characters stand inside the scroll view of the field, measured from its top left.
    static func rect(of range: NSRange) -> CGRect? {
        guard let textView, let scrollView = textView.enclosingScrollView, let window = textView.window,
              range.location >= 0, NSMaxRange(range) <= (textView.string as NSString).length else { return nil }
        let onScreen = textView.firstRect(forCharacterRange: range, actualRange: nil)
        guard onScreen.height > 0 else { return nil }
        var rect = scrollView.convert(window.convertFromScreen(onScreen), from: nil)
        if !scrollView.isFlipped { rect.origin.y = scrollView.bounds.height - rect.maxY }
        return rect
    }

    /// Scrolls the page so that this much under the field is in view.
    static func reveal(below height: CGFloat) {
        guard let scrollView = textView?.enclosingScrollView else { return }
        var rect = scrollView.bounds
        rect.size.height += height + 16
        if !scrollView.isFlipped { rect.origin.y -= height + 16 }
        scrollView.scrollToVisible(rect)
    }
}

/// The last step of a review: the summary, the verdict and the button that sends everything.
struct ReviewSheet: View {
    let store: ReviewStore
    let commitID: String
    let onSubmitted: () async -> Void

    @ViewState private var summary = ""
    @ViewState private var event = ReviewEvent.comment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let problem = ReviewRules.problem(event: event, body: summary, pendingCount: store.pending.count)
        VStack(alignment: .leading, spacing: 12) {
            Text("Finish your review").font(.headline)
            BorderedTextEditor(text: $summary, label: "Summary", minHeight: 120)
            Picker("Verdict", selection: $event) {
                Text("Comment: feedback without a verdict").tag(ReviewEvent.comment)
                Text("Approve: the changes can be merged").tag(ReviewEvent.approve)
                Text("Request changes: must be addressed before merging").tag(ReviewEvent.requestChanges)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            Text(store.pending.isEmpty ? "No comments on lines." : "\(store.pending.count) comments on lines will be sent with it.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let error = store.actionError {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            } else if let problem {
                Text(problem).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                // The button says what is about to be sent, like the merge button does.
                Button(event.buttonTitle) {
                    Task {
                        store.actionError = nil
                        guard await store.submit(event: event, body: summary, commitID: commitID) else { return }
                        dismiss()
                        await onSubmitted()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(problem != nil || store.isSending)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onDisappear { store.actionError = nil }
    }
}

extension ReviewEvent {
    var buttonTitle: LocalizedStringKey {
        switch self {
        case .comment: "Send comments"
        case .approve: "Approve"
        case .requestChanges: "Request changes"
        }
    }
}
