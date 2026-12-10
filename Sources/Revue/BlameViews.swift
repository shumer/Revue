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
        HStack(alignment: .top, spacing: 0) {
            annotation
                .frame(width: 300, alignment: .leading)
                .padding(.horizontal, 8)
            Divider()
            Text(verbatim: String(line.id))
                .frame(width: 48, alignment: .trailing)
                .foregroundStyle(.tertiary)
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

    @ViewBuilder
    private var annotation: some View {
        if line.startsRange, let commit = line.commit {
            NavigationLink(value: Route.commit(CommitRef(repository: repository, sha: commit.oid))) {
                HStack(spacing: 6) {
                    Text(commit.committedDate.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits)))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(commit.authorName)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 90, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(commit.messageHeadline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.system(size: 11))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(commit.messageHeadline)\n\(commit.authorName), \(commit.committedDate.formatted(date: .abbreviated, time: .shortened))\n\(String(commit.oid.prefix(7))). Click to open the commit.")
        } else {
            Color.clear.frame(height: 1)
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
