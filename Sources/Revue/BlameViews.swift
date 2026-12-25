import CodeHighlight
import GitHubAPI
import RevueCore
import SwiftUI

/// The open file with the commit that last changed each line beside it.
struct BlameView: View {
    let browser: RepositoryBrowser

    @ViewState private var colored: [AttributedString]?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch browser.blame {
        case .idle, .loading:
            ProgressView()
                .task(id: browser.selectedPath) { await browser.loadBlame() }
        case .failed(let error):
            ErrorStateView(error: error) { await browser.loadBlame() }
        case .loaded(let lines):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        BlameLineRow(line: line, repository: browser.repository.fullName, text: colored.flatMap { $0.indices.contains(line.id - 1) ? $0[line.id - 1] : nil })
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .task(id: colorScheme) {
                guard let path = browser.selectedPath else { return }
                colored = await CodeLineHighlighter.lines(lines.map(\.text), path: path, dark: colorScheme == .dark)
            }
        }
    }
}

struct BlameLineRow: View {
    @Environment(SettingsStore.self) private var settings
    let line: BlameLine
    let repository: String
    let text: AttributedString?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // Date and author; the commit title is in the tooltip and one click away.
            annotation
                .frame(width: 190, alignment: .leading)
                .padding(.horizontal, 8)
            Text(verbatim: String(line.id))
                .frame(width: 48, alignment: .trailing)
                .foregroundStyle(.secondary)
                .padding(.trailing, 10)
            Group {
                if let text { Text(text) } else { Text(verbatim: line.text) }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(settings.codeFont.font)
        .padding(.vertical, 1)
        .overlay(alignment: .top) {
            // A line between runs of lines from different commits.
            if line.startsRange, line.id > 1 { Divider() }
        }
    }

    /// Follows the code font, a few points smaller.
    private var annotationFont: Font {
        .system(size: max(11, CGFloat(settings.settings.codeFontSize) - 4))
    }

    @ViewBuilder
    private var annotation: some View {
        if line.startsRange, let commit = line.commit {
            NavigationLink(value: Route.commit(CommitRef(repository: repository, sha: commit.oid))) {
                HStack(spacing: 6) {
                    // "Sep 2015": a short date that cannot be read two ways.
                    Text(commit.committedDate.formatted(.dateTime.month(.abbreviated).year()))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                    Text(commit.authorName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(annotationFont)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(commit.messageHeadline)\n\(commit.authorName), \(commit.committedDate.formatted(date: .abbreviated, time: .shortened))\n\(String(commit.oid.prefix(7))). Click to open the commit.")
        } else {
            Text(verbatim: " ").font(annotationFont)
        }
    }
}

/// The commits that changed one file, newest first.
struct FileHistoryView: View {
    @ViewState private var store: PagedStore<FileHistoryQuery, CommitSummary>
    private let repository: String

    init(repository: Repository, query: FileHistoryQuery, client: GitHubClient) {
        self.repository = repository.fullName
        _store = ViewState(initialValue: PagedStore(repository: repository, query: query, client: client))
    }

    var body: some View {
        PagedList(store: store, emptyText: "No commits changed this file on this branch.") { commit in
            CommitRow(commit: commit, repository: repository)
        }
        .task { await store.reload() }
    }
}
