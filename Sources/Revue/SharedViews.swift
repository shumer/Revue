import GitHubAPI
import RevueCore
import SwiftUI

/// Where the detail side can navigate to.
enum Route: Hashable {
    case repository(Repository)
    case pullRequest(PullRequestRef)
    case commit(CommitRef)
    case check(CheckRef)
}

/// Previous, "Page N of M", Next. Shared by every paged list.
struct PagerView: View {
    let page: Int
    let pageCount: Int
    let isLoading: Bool
    let go: (Int) async -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button("Previous", systemImage: "chevron.left") { Task { await go(page - 1) } }
                .disabled(page <= 1)
            Text("Page \(page) of \(pageCount)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Next", systemImage: "chevron.right") { Task { await go(page + 1) } }
                .disabled(page >= pageCount)
        }
        .labelStyle(.iconOnly)
        .padding(8)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
            if isLoading { ProgressView().controlSize(.small).padding(.trailing, 12) }
        }
        .background(.bar)
    }
}

/// A list fed by a `PagedStore`: rows, the failure or empty state, and the pager.
struct PagedList<Query: Equatable & Sendable, Item: Identifiable & Sendable, Row: View>: View {
    let store: PagedStore<Query, Item>
    let emptyText: LocalizedStringKey
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        List {
            ForEach(store.items) { row($0) }
            if let error = store.state.error {
                ErrorStateView(error: error) { await store.reload() }
            } else if store.items.isEmpty, !store.state.isLoading, store.state.value != nil {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        // The previous page stays on screen while the next one loads; dim it so it does not look current.
        .opacity(store.state.isLoading ? 0.5 : 1)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PagerView(page: store.page, pageCount: store.pageCount, isLoading: store.state.isLoading) { await store.go(toPage: $0) }
        }
    }
}

struct CommitRow: View {
    let commit: CommitSummary
    /// "owner/name" of the repository the commit is shown in; the row then opens the commit.
    let repository: String

    var body: some View {
        NavigationLink(value: Route.commit(CommitRef(repository: repository, sha: commit.sha))) {
            HStack(spacing: 10) {
                AvatarView(url: commit.author?.avatarUrl, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(commit.title)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(String(commit.sha.prefix(7)))
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
    }

    private var subtitle: String {
        let name = commit.author?.login ?? commit.commit.author?.name ?? ""
        guard let date = commit.commit.author?.date else { return name }
        return "\(name), \(date.formatted(.relative(presentation: .named)))"
    }
}
