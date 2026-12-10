import GitHubAPI
import RevueCore
import SwiftUI

/// The "Files changed" tab: the files of a pull request, the diff of one, and the review being written.
struct FilesChangedView: View {
    let store: ReviewStore
    let pullRequest: PullRequest
    /// Called after GitHub accepted a review, so the conversation can pick it up.
    let onSubmitted: () async -> Void

    @ViewState private var isFinishing = false

    var body: some View {
        Group {
            switch store.files {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                ErrorStateView(error: error) { await store.loadFiles() }
            case .loaded(let files):
                VStack(spacing: 0) {
                    bar(files)
                    Divider()
                    ChangedFilesView(files: files, review: store)
                }
            }
        }
        .task {
            if store.files.value == nil { await store.load() }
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
            Text(store.filesTruncated ? "First \(files.count) files, the rest are on GitHub" : "\(files.count) files")
                .foregroundStyle(.secondary)
            if let error = store.threads.error {
                Label("Comments could not be loaded: \(ErrorText.describe(error))", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                Button("Try again") { Task { await store.loadThreads() } }
                    .buttonStyle(.link)
            }
            Spacer()
            if !store.pending.isEmpty {
                Text("\(store.pending.count) pending")
                    .foregroundStyle(.orange)
                    .help("Comments that will be sent with your review")
            }
            Button("Finish review...") { isFinishing = true }
                .buttonStyle(.borderedProminent)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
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
                    Text(file.file.filename)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(file.file.filename)
                    Spacer(minLength: 4)
                    let open = review?.threadCount(in: file.id) ?? 0
                    if open > 0 {
                        Label("\(open)", systemImage: "bubble.left")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Unresolved threads")
                    }
                    Text(verbatim: "+\(file.file.additions)").foregroundStyle(.green).font(.caption.monospacedDigit())
                    Text(verbatim: "-\(file.file.deletions)").foregroundStyle(.red).font(.caption.monospacedDigit())
                }
                .tag(file.id)
            }
            .frame(minWidth: 300, idealWidth: 340, maxWidth: 520)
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
                Button("Open on GitHub", systemImage: "safari") { openURL(url) }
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
                    CommentCard(author: nil, action: "pending, sent with your review", date: nil, text: comment.body, tint: .orange) {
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
            .padding(.leading, 100)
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

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            number(line.oldNumber)
            number(line.newNumber)
            Text(verbatim: marker)
                .frame(width: 18)
                .foregroundStyle(.secondary)
            Group {
                if let text { Text(text) } else { Text(verbatim: line.text) }
            }
            .foregroundStyle(line.kind == .hunk ? .secondary : .primary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(settings.codeFont.font)
        .padding(.vertical, 1)
        .background(background)
        .overlay(alignment: .topLeading) {
            if canComment {
                Button("Comment on this line", systemImage: "plus.bubble.fill", action: comment)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    .padding(.leading, 2)
                    .help("Comment on this line")
                    // Shown on hover only, but always there, so VoiceOver and keyboard users can reach it.
                    .opacity(isHovered ? 1 : 0.001)
            }
        }
        .onHover { isHovered = $0 }
    }

    private func number(_ value: Int?) -> some View {
        Text(verbatim: value.map(String.init) ?? "")
            .frame(width: 44, alignment: .trailing)
            .foregroundStyle(.tertiary)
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

    @ViewState private var isExpanded: Bool?
    @ViewState private var isReplying = false

    var body: some View {
        // A resolved thread starts folded, as on GitHub.
        let expanded = isExpanded ?? !thread.isResolved
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if thread.isResolved {
                    Label("Resolved", systemImage: "checkmark.circle").foregroundStyle(.green)
                }
                if thread.isOutdated {
                    Label("Outdated", systemImage: "clock.arrow.circlepath").foregroundStyle(.orange)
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
                ForEach(thread.replies) { comment in
                    CommentCard(author: comment.author, action: "commented", date: comment.createdAt, text: comment.body, tint: nil)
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

/// A text field with a button that names what happens to the text. Used for line comments and replies.
struct CommentComposer: View {
    let prompt: LocalizedStringKey
    let action: LocalizedStringKey
    /// Returns false when the text was not accepted, so it stays in the field.
    let submit: (String) async -> Bool
    let cancel: () -> Void

    @ViewState private var text = ""
    @ViewState private var isBusy = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextEditor(text: $text)
                .font(.body)
                .frame(minHeight: 70, maxHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                .focused($isFocused)
                .accessibilityLabel(Text(prompt))
            HStack {
                Text(prompt).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel)
                Button(action) {
                    isBusy = true
                    Task {
                        if await submit(text) { text = "" }
                        isBusy = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isBusy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.small)
        }
        .onAppear { isFocused = true }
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
            TextEditor(text: $summary)
                .font(.body)
                .frame(minHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                .accessibilityLabel("Summary")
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
                Button("Submit review") {
                    Task {
                        store.actionError = nil
                        guard await store.submit(event: event, body: summary, commitID: commitID) else { return }
                        dismiss()
                        await onSubmitted()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(problem != nil || store.isSending)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onDisappear { store.actionError = nil }
    }
}
