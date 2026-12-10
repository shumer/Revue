import GitHubAPI
import RevueCore
import SwiftUI

extension PullRequestStatus {
    var title: LocalizedStringKey {
        switch self {
        case .open: "Open"
        case .draft: "Draft"
        case .merged: "Merged"
        case .closed: "Closed"
        }
    }

    var systemImage: String {
        switch self {
        case .open: "arrow.triangle.pull"
        case .draft: "pencil.circle"
        case .merged: "arrow.triangle.merge"
        case .closed: "xmark.circle"
        }
    }

    var color: Color {
        switch self {
        case .open: .green
        case .draft: .secondary
        case .merged: .purple
        case .closed: .red
        }
    }
}

struct StatusBadge: View {
    let status: PullRequestStatus

    var body: some View {
        Label(status.title, systemImage: status.systemImage)
            .font(.callout.weight(.medium))
            .foregroundStyle(status.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(status.color.opacity(0.14), in: Capsule())
    }
}

/// A paged list of pull requests. Used by the repository tab and by the sidebar queues.
struct PullRequestListView: View {
    let store: PagedStore<PullRequestQuery, PullRequestSummary>
    /// Queues span repositories, so their rows name the repository.
    let showsRepository: Bool

    var body: some View {
        PagedList(store: store, emptyText: "No pull requests here.") { item in
            NavigationLink(value: Route.pullRequest(item.ref)) {
                HStack(spacing: 10) {
                    Image(systemName: item.status.systemImage)
                        .foregroundStyle(item.status.color)
                        .help(Text(item.status.title))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .lineLimit(1)
                        Text(subtitle(item))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    ForEach(item.labels.prefix(3), id: \.name) { label in
                        Text(label.name)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    Text(item.updatedAt.formatted(.relative(presentation: .named)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func subtitle(_ item: PullRequestSummary) -> String {
        let place = showsRepository ? "\(item.ref.repository) #\(item.ref.number)" : "#\(item.ref.number)"
        guard let author = item.author?.login else { return place }
        return "\(place) by \(author)"
    }
}

/// The "Pull requests" tab of a repository.
struct RepositoryPullRequestsView: View {
    @ViewState private var store: PagedStore<PullRequestQuery, PullRequestSummary>
    @ViewState private var filter = PullRequestFilter.open
    @ViewState private var isCreating = false
    /// The pull request that was just created; it opens at once.
    @ViewState private var created: PullRequestRef?
    @Environment(AccountStore.self) private var accounts
    private let repository: Repository
    private let client: GitHubClient

    init(repository: Repository, client: GitHubClient) {
        self.repository = repository
        self.client = client
        _store = ViewState(initialValue: PagedStore(query: .repository(repository.fullName, .open), client: client))
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("State", selection: $filter) {
                Text("Open").tag(PullRequestFilter.open)
                Text("Closed").tag(PullRequestFilter.closed)
                Text("All").tag(PullRequestFilter.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(8)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                Button("New pull request...") { isCreating = true }
                    .padding(.trailing, 12)
            }
            Divider()
            PullRequestListView(store: store, showsRepository: false)
        }
        .task(id: filter) { await store.load(.repository(repository.fullName, filter)) }
        .sheet(isPresented: $isCreating) {
            NewPullRequestSheet(repository: repository, viewer: accounts.selected?.login, client: client) { ref in
                created = ref
                // From a fork the pull request lands in the original, so it may not belong to this list.
                if ref.repository == repository.fullName { await store.reload() }
            }
        }
        .navigationDestination(item: $created) { PullRequestView(ref: $0, client: client) }
    }
}

/// A sidebar queue: pull requests across repositories.
struct PullRequestQueueView: View {
    @ViewState private var store: PagedStore<PullRequestQuery, PullRequestSummary>
    private let title: LocalizedStringKey

    init(query: PullRequestQuery, title: LocalizedStringKey, client: GitHubClient) {
        self.title = title
        _store = ViewState(initialValue: PagedStore(query: query, client: client))
    }

    var body: some View {
        PullRequestListView(store: store, showsRepository: true)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem {
                    Button("Reload", systemImage: "arrow.clockwise") { Task { await store.reload() } }
                        .help("Reload")
                }
            }
            .task { await store.reload() }
    }
}

struct PullRequestView: View {
    private enum Tab: Hashable { case conversation, commits, files }

    @ViewState private var store: PullRequestStore
    @ViewState private var review: ReviewStore
    @ViewState private var tab = Tab.conversation
    @Environment(\.openURL) private var openURL

    init(ref: PullRequestRef, client: GitHubClient) {
        _store = ViewState(initialValue: PullRequestStore(ref: ref, client: client))
        _review = ViewState(initialValue: ReviewStore(ref: ref, client: client))
    }

    var body: some View {
        Group {
            switch store.pullRequest {
            case .idle, .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                ErrorStateView(error: error) { await store.load() }
            case .loaded(let pullRequest):
                VStack(alignment: .leading, spacing: 0) {
                    header(pullRequest)
                    Divider()
                    switch tab {
                    case .conversation: conversation(pullRequest)
                    case .commits: commits
                    case .files: FilesChangedView(store: review, pullRequest: pullRequest) { await store.loadTimeline() }
                    }
                }
            }
        }
        .navigationTitle("#\(String(store.ref.number))")
        .navigationSubtitle(store.ref.repository)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    Text("Conversation").tag(Tab.conversation)
                    Text("Commits").tag(Tab.commits)
                    Text("Files changed").tag(Tab.files)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItem {
                Button("Reload", systemImage: "arrow.clockwise") {
                    Task {
                        await store.load()
                        // Pending comments stay; only what GitHub holds is fetched again.
                        if review.files.value != nil { await review.load() }
                    }
                }
                .help("Reload")
            }
            ToolbarItem {
                Button("Open on GitHub", systemImage: "safari") {
                    if let url = store.pullRequest.value?.htmlUrl { openURL(url) }
                }
                .help("Open on GitHub")
            }
        }
        .task { await store.load() }
    }

    private func header(_ pullRequest: PullRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(pullRequest.title)
                .font(.title2)
                .textSelection(.enabled)
            HStack(spacing: 10) {
                StatusBadge(status: pullRequest.status)
                Text("\(pullRequest.user?.login ?? "Someone") wants to merge \(pullRequest.head.label ?? pullRequest.head.ref) into \(pullRequest.base.ref)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if let additions = pullRequest.additions, let deletions = pullRequest.deletions {
                    Text(verbatim: "+\(additions)").foregroundStyle(.green)
                    Text(verbatim: "-\(deletions)").foregroundStyle(.red)
                }
                if let files = pullRequest.changedFiles {
                    Text("\(files) files").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            if pullRequest.status == .open || pullRequest.status == .draft {
                mergeability(pullRequest)
            }
            PullRequestActionsBar(store: store, pullRequest: pullRequest)
        }
        .padding(16)
    }

    @ViewBuilder
    private func mergeability(_ pullRequest: PullRequest) -> some View {
        switch (pullRequest.mergeable, pullRequest.mergeableState) {
        case (nil, _):
            Label("GitHub is still checking whether this can be merged.", systemImage: "hourglass")
                .font(.callout).foregroundStyle(.secondary)
        case (false, _):
            Label("This branch has conflicts with the base branch.", systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.orange)
        case (true, "clean"):
            Label("No conflicts, ready to merge.", systemImage: "checkmark.circle")
                .font(.callout).foregroundStyle(.green)
        case (true, "blocked"):
            Label("No conflicts, but merging is blocked by a required review or check.", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary)
        case (true, "behind"):
            Label("No conflicts, but the branch is behind the base branch.", systemImage: "arrow.down.circle")
                .font(.callout).foregroundStyle(.secondary)
        case (true, "unstable"):
            Label("No conflicts, but some checks are failing or still running.", systemImage: "exclamationmark.circle")
                .font(.callout).foregroundStyle(.orange)
        case (true, _):
            Label("No conflicts with the base branch.", systemImage: "checkmark.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func conversation(_ pullRequest: PullRequest) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                CommentCard(author: pullRequest.user, action: "opened this pull request", date: pullRequest.createdAt,
                            text: pullRequest.body ?? "", tint: nil)
                switch store.timeline {
                case .idle, .loading:
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                case .failed(let error):
                    ErrorStateView(error: error) { await store.loadTimeline() }
                case .loaded(let entries):
                    ForEach(entries) { entry in
                        CommentCard(author: entry.author, action: entry.kind.action, date: entry.date, text: entry.body, tint: entry.kind.tint)
                    }
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private var commits: some View {
        switch store.commits {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task { await store.loadCommits() }
        case .failed(let error):
            ErrorStateView(error: error) { await store.loadCommits() }
        case .loaded(let commits):
            List(commits) { CommitRow(commit: $0, repository: store.ref.repository) }
        }
    }
}

extension TimelineEntry.Kind {
    var action: LocalizedStringKey {
        switch self {
        case .comment: "commented"
        case .approved: "approved these changes"
        case .changesRequested: "requested changes"
        case .reviewed: "reviewed"
        case .dismissed: "left a review that was dismissed"
        }
    }

    var tint: Color? {
        switch self {
        case .approved: .green
        case .changesRequested: .red
        case .comment, .reviewed, .dismissed: nil
        }
    }
}

/// One entry of a conversation: who did what and when, then the text.
struct CommentCard<Accessory: View>: View {
    let author: Owner?
    let action: LocalizedStringKey
    /// Nil for something that was not sent yet.
    let date: Date?
    let text: String
    let tint: Color?
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let author {
                    AvatarView(url: author.avatarUrl, size: 22)
                    Text(author.login).fontWeight(.medium)
                } else if date != nil {
                    Text("ghost").fontWeight(.medium)
                }
                Text(action).foregroundStyle(tint ?? .secondary)
                Spacer()
                if let date {
                    Text(date.formatted(.relative(presentation: .named)))
                        .foregroundStyle(.secondary)
                        .help(date.formatted(date: .abbreviated, time: .shortened))
                }
                accessory()
            }
            .font(.callout)
            if !text.isEmpty {
                MarkdownText(text: text)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder((tint ?? .clear).opacity(0.5)))
    }
}

extension CommentCard where Accessory == EmptyView {
    init(author: Owner?, action: LocalizedStringKey, date: Date?, text: String, tint: Color?) {
        self.init(author: author, action: action, date: date, text: text, tint: tint) { EmptyView() }
    }
}
