import GitHubAPI
import RevueCore
import SwiftUI

/// One commit: its message and the diff of every file it changed. Read-only.
struct CommitView: View {
    @ViewState private var store: CommitStore
    @Environment(\.openURL) private var openURL

    init(ref: CommitRef, client: GitHubClient) {
        _store = ViewState(initialValue: CommitStore(ref: ref, client: client))
    }

    var body: some View {
        Group {
            switch store.commit {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                ErrorStateView(error: error) { await store.load() }
            case .loaded(let commit):
                VStack(alignment: .leading, spacing: 0) {
                    header(commit)
                    Divider()
                    ChangedFilesView(files: store.files, review: nil)
                }
            }
        }
        .navigationTitle(String(store.ref.sha.prefix(7)))
        .navigationSubtitle(store.ref.repository)
        .toolbar {
            ToolbarItem {
                Button("Open on GitHub", systemImage: "safari") {
                    if let url = store.commit.value?.htmlUrl { openURL(url) }
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .help("Open on GitHub (Shift-Command-O)")
            }
        }
        .task { await store.load() }
    }

    private func header(_ commit: CommitDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(commit.title)
                .font(.title2)
                .textSelection(.enabled)
            if !commit.body.isEmpty {
                ScrollView {
                    Text(commit.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                AvatarView(url: commit.author?.avatarUrl, size: 18)
                Text(commit.author?.login ?? commit.commit.author?.name ?? "Unknown")
                if let date = commit.commit.author?.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                }
                Text(commit.sha)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if commit.parents.count > 1 {
                    Text("Merge of \(commit.parents.count) commits").foregroundStyle(.secondary)
                }
                if let stats = commit.stats {
                    Text(verbatim: "+\(stats.additions)").foregroundStyle(.green)
                    Text(verbatim: "-\(stats.deletions)").foregroundStyle(.red)
                }
                Text(store.filesTruncated ? "First \(store.files.count) files" : "\(store.files.count) files")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .padding(16)
    }
}
