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
        case .open: .added
        case .draft: .secondary
        case .merged: .purple
        case .closed: .red
        }
    }
}

extension ReviewStanding {
    var title: LocalizedStringKey {
        switch self {
        case .approved: "Approved"
        case .changesRequested: "Changes requested"
        case .reviewRequired: "Review required"
        }
    }

    var systemImage: String {
        switch self {
        case .approved: "checkmark"
        case .changesRequested: "xmark"
        case .reviewRequired: "eye"
        }
    }

    var tint: Color {
        switch self {
        case .approved: .added
        case .changesRequested: .red
        case .reviewRequired: .secondary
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

    var body: some View {
        PagedList(store: store, emptyText: "No pull requests here.", groups: isQueue ? { $0.groupedByRepository } : nil) { item in
            NavigationLink(value: Route.pullRequest(item.ref)) {
                switch store.query {
                case .repository: RepositoryPullRequestRow(item: item)
                case .authored: OwnPullRequestRow(item: item)
                case .reviewRequested: ReviewRequestRow(item: item)
                }
            }
        }
        // Checks, reviews and comment counts change while the list is open.
        .refreshed { await store.refresh() }
    }

    /// Queues span repositories, so their rows stand under the name of the repository.
    private var isQueue: Bool {
        if case .repository = store.query { false } else { true }
    }
}

/// A row in the list of one repository: everything about the pull request, whoever opened it.
private struct RepositoryPullRequestRow: View {
    let item: PullRequestSummary

    var body: some View {
        HStack(spacing: 12) {
            PullRequestAvatar(item: item)
            VStack(alignment: .leading, spacing: 3) {
                PullRequestTitle(item: item)
                HStack(spacing: 6) {
                    if item.status != .open {
                        Text(item.status.title).foregroundStyle(item.status.color)
                        Text(verbatim: "·")
                    }
                    Text(verbatim: "#\(item.ref.number)")
                        .monospacedDigit()
                    if let author = item.author?.login {
                        Text(verbatim: "·")
                        Text(author)
                    }
                    if let review = item.signals?.review {
                        Text(verbatim: "·")
                        ReviewStandingLabel(review: review)
                    }
                    if let signals = item.signals, signals.comments > 0 {
                        Text(verbatim: "·")
                        CommentCounts(signals: signals)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 12)
            PullRequestLabelsAndDate(item: item)
        }
        .padding(.vertical, 6)
    }
}

/// A row of "My pull requests". The heading names the repository and every row has the same author, so what
/// is left is what tells one from another, on one line.
private struct OwnPullRequestRow: View {
    let item: PullRequestSummary

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.status.systemImage)
                .foregroundStyle(item.status.color)
                .frame(width: 18)
                .help(Text(item.status.title))
                .accessibilityLabel(Text(item.status.title))
            PullRequestNumber(number: item.ref.number)
            PullRequestTitle(item: item)
            Spacer(minLength: 12)
            QueueSignals(signals: item.signals)
            PullRequestLabelsAndDate(item: item)
        }
        .padding(.vertical, 4)
    }
}

/// A row of "Waiting for review". Here the author is what the row is recognised by.
private struct ReviewRequestRow: View {
    let item: PullRequestSummary

    var body: some View {
        HStack(spacing: 12) {
            PullRequestAvatar(item: item)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    PullRequestNumber(number: item.ref.number)
                    PullRequestTitle(item: item)
                }
                HStack(spacing: 6) {
                    if let author = item.author?.login { Text(author) }
                    if item.status != .open {
                        Text(verbatim: "·")
                        Text(item.status.title).foregroundStyle(item.status.color)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 12)
            QueueSignals(signals: item.signals)
            PullRequestLabelsAndDate(item: item)
        }
        .padding(.vertical, 6)
    }
}

/// Who opened it, with the state of the pull request in the corner.
private struct PullRequestAvatar: View {
    let item: PullRequestSummary

    var body: some View {
        AvatarView(url: item.author?.avatarUrl, size: 32)
            .overlay(alignment: .bottomTrailing) {
                // Open is what nearly every row is; a badge on all of them marks nothing.
                if item.status != .open {
                    Image(systemName: item.status.systemImage)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(item.status.color, in: Circle())
                        .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
                        .offset(x: 4, y: 4)
                        .help(Text(item.status.title))
                }
            }
    }
}

/// The number in a column of its own, so the titles start on one line.
private struct PullRequestNumber: View {
    let number: Int

    var body: some View {
        Text(verbatim: "#\(number)")
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize()
            .frame(minWidth: 40, alignment: .leading)
    }
}

private struct PullRequestTitle: View {
    let item: PullRequestSummary

    var body: some View {
        HStack(spacing: 6) {
            Text(item.title)
                .fontWeight(.medium)
                .lineLimit(1)
            if let checks = item.signals?.checks {
                Image(systemName: checks.systemImage)
                    .font(.callout)
                    .foregroundStyle(checks.tint)
                    .help(Text("Checks: \(Text(checks.title))"))
            }
        }
    }
}

private struct ReviewStandingLabel: View {
    let review: ReviewStanding

    var body: some View {
        Label(review.title, systemImage: review.systemImage)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(review.tint)
    }
}

private struct CommentCounts: View {
    let signals: PullRequestSignals

    var body: some View {
        Label("\(signals.comments)", systemImage: "bubble.left")
            .labelStyle(.titleAndIcon)
            .monospacedDigit()
            .help(signals.comments == 1 ? "1 comment" : "\(signals.comments) comments")
        // Threads on lines still waiting for an answer or a fix are what a reviewer comes back for.
        if signals.openThreads > 0 {
            OpenThreadsLabel(count: signals.openThreads)
                .help("Threads on lines of the diff that are not resolved")
        }
    }
}

/// The verdict and the comments of a row in a queue. "Review required" is what nearly every row there is, so
/// it is left out.
private struct QueueSignals: View {
    let signals: PullRequestSignals?

    var body: some View {
        if let signals {
            HStack(spacing: 10) {
                if let review = signals.review, review != .reviewRequired { ReviewStandingLabel(review: review) }
                if signals.comments > 0 { CommentCounts(signals: signals) }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize()
        }
    }
}

private struct PullRequestLabelsAndDate: View {
    let item: PullRequestSummary

    var body: some View {
        ForEach(item.labels.prefix(3), id: \.name) { LabelChip(label: $0) }
        RelativeDateText(date: item.updatedAt)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(minWidth: 90, alignment: .trailing)
    }
}

/// The "Pull requests" tab of a repository.
struct RepositoryPullRequestsView: View {
    @ViewState private var store: PagedStore<PullRequestQuery, PullRequestSummary>
    @ViewState private var filter = PullRequestFilter.open
    @ViewState private var isCreating = false
    @Environment(AccountStore.self) private var accounts
    @Environment(\.openRoute) private var openRoute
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
            PullRequestListView(store: store)
        }
        .task(id: filter) { await store.load(.repository(repository.fullName, filter)) }
        .sheet(isPresented: $isCreating) {
            NewPullRequestSheet(repository: repository, viewer: accounts.selected?.login, client: client) { ref in
                // The new pull request opens at once.
                openRoute(.pullRequest(ref))
                // From a fork the pull request lands in the original, so it may not belong to this list.
                if ref.repository == repository.fullName { await store.reload() }
            }
        }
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
        PullRequestListView(store: store)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem { ReloadButton { await store.reload() } }
            }
            .task { await store.reload() }
    }
}

/// How many threads on lines nobody resolved yet.
struct OpenThreadsLabel: View {
    let count: Int

    var body: some View {
        Label(count == 1 ? "1 open thread" : "\(count) open threads", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            .labelStyle(.titleAndIcon)
            .foregroundStyle(Color.caution)
    }
}

struct PullRequestView: View {
    private enum Tab: Hashable { case conversation, commits, files }

    @ViewState private var store: PullRequestStore
    @ViewState private var review: ReviewStore
    @ViewState private var tab = Tab.conversation
    @ViewState private var isFinishingReview = false
    @ViewState private var isMerging = false
    /// Wide enough for the reviewers, the checks and the merge card to stand beside the conversation.
    @ViewState private var isWide = false
    /// Bumped by a click on the checks in the header, to bring the checks card into view.
    @ViewState private var checksSignal = 0
    /// An item or a thread of the conversation to bring into view; cleared once it is.
    @ViewState private var scrollTarget: String?

    init(ref: PullRequestRef, viewer: String?, client: GitHubClient) {
        _store = ViewState(initialValue: PullRequestStore(ref: ref, viewer: viewer, client: client))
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
                        // With the side column the header is as wide as the content under it, and both
                        // stand in the middle, so a very wide window has no dead half.
                        .frame(maxWidth: isCentered ? Self.contentWidth : .infinity, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    Divider()
                    switch tab {
                    case .conversation: conversation(pullRequest)
                    case .commits: commits
                    case .files:
                        FilesChangedView(store: review, pullRequest: pullRequest, isFinishing: $isFinishingReview) { await store.loadTimeline() }
                    }
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.wideWidth } action: { isWide = $0 }
        // For the comment fields under it, which offer the people of this pull request after an "@".
        .environment(store)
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
            if tab == .files, store.pullRequest.value != nil {
                // What a reviewer came for, where the eye lands, with what is waiting to be sent.
                ToolbarItem(placement: .primaryAction) {
                    Button(review.pending.isEmpty ? "Finish review..." : "Finish review (\(review.pending.count))...") { isFinishingReview = true }
                        .buttonStyle(.borderedProminent)
                        .help("Write the summary, choose the verdict and send the review with its comments")
                }
            }
            ToolbarItem {
                ReloadButton {
                    await store.load()
                    await store.loadDetails()
                    // Pending comments stay; only what GitHub holds is fetched again.
                    if review.files.value != nil { await review.load() } else { await review.loadThreads() }
                }
            }
            if let pullRequest = store.pullRequest.value {
                ToolbarItem { ClaudeReviewButton(pullRequest: pullRequest, ref: store.ref) }
            }
            ToolbarItem { OpenOnGitHubButton(url: store.pullRequest.value?.htmlUrl) }
        }
        .tabShortcuts([Tab.conversation, .commits, .files], selection: $tab)
        // A review without a summary is in the conversation only when it started a thread.
        .onChange(of: review.reviewsWithThreads, initial: true) { store.reviewsWithThreads = review.reviewsWithThreads }
        .task {
            async let threads: Void = review.loadThreads()
            async let details: Void = store.loadDetails()
            await store.load()
            _ = await (threads, details)
            // Running checks and a review awaited from Copilot are looked at again without a click,
            // until this screen is left.
            await Polling.every(Polling.checksInterval) {
                await store.refreshRunningChecks()
                if await store.refreshAwaitedCopilot() { await review.loadThreads() }
            }
        }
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
                // Beside the conversation the checks have a section of their own.
                if !isCentered { checksChip }
                // The size of the change belongs with what is said about it, not at the far edge.
                if let additions = pullRequest.additions, let deletions = pullRequest.deletions {
                    Text(verbatim: "+\(additions)").foregroundStyle(Color.added)
                    Text(verbatim: "-\(deletions)").foregroundStyle(Color.removed)
                }
                if let files = pullRequest.changedFiles {
                    Text("\(files) files").foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .font(.callout)
            // The diff and the commits need the room; the reviewers are on the conversation, and in a wide window beside it.
            if tab == .conversation, !isWide, pullRequest.status == .open || pullRequest.status == .draft {
                ReviewersBar(store: store, pullRequest: pullRequest) { scrollTarget = $0 }
            }
        }
        // In line with the text inside the cards of the conversation.
        .padding(.horizontal, tab == .conversation ? 28 : 16)
        .padding(.vertical, tab == .conversation ? 16 : 10)
    }

    /// The conversation with its side column, in the middle of a wide window.
    private var isCentered: Bool { isWide && tab == .conversation }

    /// How the checks stand, on every tab. A click shows the card with each of them.
    @ViewBuilder
    private var checksChip: some View {
        if let summary = store.checks.value.flatMap(CheckSummary.init) {
            Button {
                tab = .conversation
                checksSignal += 1
            } label: {
                Label(summary.counts, systemImage: summary.state.systemImage)
                    .foregroundStyle(summary.state.tint)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("\(summary.title). Click to see the checks.")
        }
    }

    /// The text column with its margins, the side column, and the line between them.
    private nonisolated static let textWidth: CGFloat = 860
    private nonisolated static let sideWidth: CGFloat = 300
    private nonisolated static let contentWidth = textWidth + 32 + 1 + sideWidth
    private nonisolated static let wideWidth = contentWidth + 24

    private func conversation(_ pullRequest: PullRequest) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    conversationItems(pullRequest)
                        // Text is read in a column, not across the whole of a wide window.
                        .frame(maxWidth: Self.textWidth, alignment: .leading)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: checksSignal) {
                    withAnimation { proxy.scrollTo(Self.checksAnchor, anchor: .top) }
                }
                .onChange(of: scrollTarget) {
                    guard let target = scrollTarget else { return }
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
                    scrollTarget = nil
                }
            }
            if isWide {
                Divider()
                // What a wide window leaves empty holds what is otherwise a scroll away: who reviews, how the
                // checks stand and what can be done. Sections with rules between them, not more cards.
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if pullRequest.status == .open || pullRequest.status == .draft {
                            ReviewersBar(store: store, pullRequest: pullRequest, asRows: true) { scrollTarget = $0 }
                            Divider()
                        }
                        ChecksView(checks: store.checks, repository: store.ref.repository, isPlain: true) { await store.loadChecks() }
                        MergeCard(store: store, pullRequest: pullRequest, isMerging: $isMerging, isPlain: true)
                        Divider()
                        PullRequestDetailsBar(store: store, pullRequest: pullRequest)
                    }
                    .padding(16)
                }
                .frame(width: Self.sideWidth)
            }
        }
        .frame(maxWidth: isWide ? Self.contentWidth : .infinity)
        .frame(maxWidth: .infinity)
        // On the screen, not on the card: a card scrolled out of a lazy stack would not show it.
        .refusalAlert(store.sender, isHeld: isMerging)
        // A reply or a resolve sent from a thread in the conversation.
        .refusalAlert(review.sender)
    }

    /// The first unresolved thread that the conversation shows: one whose review is among the loaded ones.
    private var firstOpenThread: ReviewThread? {
        let shown = Set((store.timeline.value ?? []).compactMap { item -> Int? in
            if case .entry(let entry) = item { entry.reviewID } else { nil }
        })
        return review.openThreads.first { $0.reviewID.map(shown.contains) == true }
    }

    /// The checks and the merge card under the conversation, where there is no room beside it.
    @ViewBuilder
    private func status(_ pullRequest: PullRequest) -> some View {
        ChecksView(checks: store.checks, repository: store.ref.repository) { await store.loadChecks() }
            .id(Self.checksAnchor)
        MergeCard(store: store, pullRequest: pullRequest, isMerging: $isMerging)
        // Folded: under the conversation these blocks would push the comment field a screen away.
        DisclosureGroup("Details") {
            PullRequestDetailsBar(store: store, pullRequest: pullRequest)
                .padding(.top, 8)
        }
        .section(isPlain: false)
    }

    private static let checksAnchor = "checks"

    private func conversationItems(_ pullRequest: PullRequest) -> some View {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !review.openThreads.isEmpty {
                    HStack(spacing: 12) {
                        OpenThreadsLabel(count: review.openThreads.count)
                        if let thread = firstOpenThread {
                            Button("Show the first") { scrollTarget = thread.id }
                                .buttonStyle(.link)
                        }
                    }
                    .font(.callout)
                    .padding(.horizontal, 12)
                }
                CommentCard(author: pullRequest.user, action: "opened this pull request", date: pullRequest.createdAt,
                            text: PullRequestBody.withoutRepeatedTitle(pullRequest.body ?? "", title: pullRequest.title), tint: nil,
                            edit: .init(source: pullRequest.body ?? "", save: { await store.editDescription($0) }))
                switch store.timeline {
                case .idle, .loading:
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                case .failed(let error):
                    ErrorStateView(error: error) { await store.loadTimeline() }
                case .loaded(let items):
                    ForEach(items) { item in
                        switch item {
                        case .entry(let entry):
                            CommentCard(author: entry.author, action: entry.kind.action, date: entry.date, text: entry.body, tint: entry.kind.tint,
                                        edit: edit(of: entry))
                            // The comments a review left on lines, where they can be answered and resolved.
                            if let id = entry.reviewID {
                                ForEach(review.threads(startedBy: id)) { thread in
                                    ThreadView(thread: thread, store: review, showsPlace: true)
                                        .padding(.leading, 24)
                                }
                            }
                        case .commits(let commits):
                            pushedCommits(commits)
                        case .event(let event):
                            EventRow(event: event)
                        }
                    }
                    HStack(spacing: 12) { ThreadsProblem(store: review) }
                        .font(.callout)
                        .padding(.horizontal, 12)
                    if store.timelineIsCut {
                        Label("This conversation is longer than what is loaded here. Open it on GitHub for the rest.", systemImage: "ellipsis.circle")
                            .font(.callout).foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                    }
                }
                if !isWide { status(pullRequest) }
                // A comment on the pull request as a whole; comments on lines are written in the diff.
                VStack(alignment: .leading, spacing: 8) {
                    Text("Add a comment").font(.headline)
                    CommentComposer(prompt: "Sent at once to the conversation. Markdown works.", action: "Comment",
                                    submit: { await store.comment($0) }, cancel: nil)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
            }
    }

    /// A review without a summary has no text to change: GitHub takes none for it later.
    private func edit(of entry: TimelineEntry) -> CommentCard<EmptyView>.Edit? {
        guard let id = entry.commentID, !entry.body.isEmpty else { return nil }
        return .init(save: { await store.edit(id, text: $0) }, delete: id.canBeDeleted ? { await store.delete(id) } : nil)
    }

    /// Commits between two entries of the conversation, each opening the commit.
    private func pushedCommits(_ commits: [CommitSummary]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(commits.count == 1 ? "1 commit" : "\(commits.count) commits", systemImage: "arrow.triangle.branch")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(commits) { commit in
                CommitRow(commit: commit, repository: store.ref.repository)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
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
        case .approved: .added
        case .changesRequested: .red
        case .comment, .reviewed, .dismissed: nil
        }
    }
}

extension TimelineEvent.Kind {
    var systemImage: String {
        switch self {
        case .reviewRequest: "eye"
        case .label: "tag"
        case .forcePush: "arrow.up.circle"
        case .closed: "xmark.circle"
        case .reopened: "arrow.counterclockwise.circle"
        case .merged: "arrow.triangle.merge"
        case .renamed: "pencil"
        case .assignment: "person"
        case .draft: "pencil.circle"
        case .branch: "arrow.triangle.branch"
        case .dismissal: "xmark.bin"
        }
    }

    var tint: Color {
        switch self {
        case .merged: .purple
        case .closed: .red
        case .reopened: .added
        case .forcePush: .caution
        case .reviewRequest, .label, .renamed, .assignment, .draft, .branch, .dismissal: .secondary
        }
    }
}

/// One line of the conversation that is not a comment: who did what, and when.
struct EventRow: View {
    let event: TimelineEvent

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: event.kind.systemImage)
                .foregroundStyle(event.kind.tint)
                .frame(width: 18)
            AvatarView(url: event.actor?.avatarUrl, size: 18)
            Text(verbatim: "\(event.actor?.login ?? "ghost") \(event.text)")
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer()
            RelativeDateText(date: event.date).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 12)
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
    /// How the author changes the text. Offered only when the account that is looking wrote it.
    var edit: Edit?
    @ViewBuilder let accessory: () -> Accessory

    struct Edit {
        /// The text as GitHub has it, when the card shows it in another form.
        var source: String?
        /// Returns false when GitHub refused, so the text stays in the field.
        let save: (String) async -> Bool
        /// Nil for a text that cannot be deleted: a description, the summary of a review.
        var delete: (() async -> Void)?
    }

    @ViewState private var isEditing = false
    @ViewState private var isConfirmingDelete = false
    @Environment(PullRequestStore.self) private var pullRequest: PullRequestStore?

    var body: some View {
        let own = pullRequest?.isOwn(author) == true ? edit : nil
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
                    RelativeDateText(date: date).foregroundStyle(.secondary)
                }
                accessory()
                if let own, !isEditing {
                    Button("Edit") { isEditing = true }
                        .buttonStyle(.link)
                    if own.delete != nil {
                        Button("Delete...", role: .destructive) { isConfirmingDelete = true }
                            .buttonStyle(.link)
                    }
                }
            }
            .font(.callout)
            if let own, isEditing {
                let source = own.source ?? text
                CommentComposer(prompt: "Markdown works.", action: "Save", initialText: source) { new in
                    // Nothing changed, nothing to send.
                    let saved = if new == source { true } else { await own.save(new) }
                    if saved { isEditing = false }
                    return saved
                } cancel: {
                    isEditing = false
                }
            } else if !text.isEmpty {
                MarkdownText(text: text)
            }
        }
        .confirmationDialog("Delete this comment?", isPresented: $isConfirmingDelete) {
            Button("Delete comment", role: .destructive) { Task { await own?.delete?() } }
        } message: {
            Text("It is removed from the pull request for everyone and cannot be restored.")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(tint: tint)
    }
}

extension CommentCard where Accessory == EmptyView {
    init(author: Owner?, action: LocalizedStringKey, date: Date?, text: String, tint: Color?, edit: Edit? = nil) {
        self.init(author: author, action: action, date: date, text: text, tint: tint, edit: edit) { EmptyView() }
    }
}

extension CheckState {
    var systemImage: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .pending: "clock"
        case .cancelled: "slash.circle"
        case .skipped: "arrow.uturn.right.circle"
        case .neutral: "circle"
        }
    }

    var tint: Color {
        switch self {
        case .success: .added
        case .failure: .red
        case .pending: .caution
        case .cancelled, .skipped, .neutral: .secondary
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .success: "Passed"
        case .failure: "Failed"
        case .pending: "Running"
        case .cancelled: "Cancelled"
        case .skipped: "Skipped"
        case .neutral: "Finished"
        }
    }
}

/// The checks of the head commit under the conversation: one line that sums them up, then each check
/// opening its details, where a job can be started again or cancelled. Running checks refresh by themselves.
struct ChecksView: View {
    let checks: Loadable<[Check]>
    let repository: String
    /// A section of the side column, with a heading and a rule under it, instead of a card.
    var isPlain = false
    let retry: () async -> Void
    @ViewState private var isExpanded = false

    /// How far the rows stand in from the edge: a card has an inside, a section does not.
    private var inset: CGFloat { isPlain ? 0 : 14 }
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch checks {
        case .idle:
            EmptyView()
        case .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        case .failed(let error):
            box {
                Label("The checks could not be loaded. \(ErrorText.describe(error))", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Try again") { Task { await retry() } }
            }
        case .loaded(let checks):
            if let summary = CheckSummary(checks) {
                VStack(alignment: .leading, spacing: 0) {
                    if isPlain { Text("Checks").sideTitle().padding(.bottom, 8) }
                    header(summary)
                    if isExpanded {
                        ForEach(checks) { check in
                            Divider()
                            row(check)
                        }
                    }
                    if isPlain { Divider().padding(.top, 14) }
                }
                .modifier(ChecksFrame(isPlain: isPlain, tint: summary.state == .success ? nil : summary.state.tint))
                // What needs attention is shown without a click.
                .onChange(of: summary.state, initial: true) { isExpanded = summary.state != .success }
            }
        }
    }

    /// The verdict with the counts under it. A click on it shows or hides the list.
    private func header(_ summary: CheckSummary) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: summary.state.systemImage)
                    .font(.title)
                    .foregroundStyle(summary.state.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.title).font(.headline)
                    Text(summary.counts).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if !isPlain { Text(isExpanded ? "Hide checks" : "Show checks").font(.callout).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .padding(.horizontal, inset)
            .padding(.vertical, isPlain ? 2 : 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "Hide the checks" : "Show the checks")
    }

    /// One check. The whole row opens it: inside the app when it is a check run, in the browser when it is
    /// a commit status, which is only a link to the service that reported it.
    @ViewBuilder
    private func row(_ check: Check) -> some View {
        if let run = check.run {
            NavigationLink(value: Route.check(CheckRef(repository: repository, id: run.id, isActionsJob: run.isActionsJob))) {
                rowLabel(check, trailing: "chevron.right")
            }
            .buttonStyle(.plain)
            .help("Show the steps and the log")
        } else if let url = check.url {
            Button { openURL(url) } label: { rowLabel(check, trailing: "arrow.up.right") }
                .buttonStyle(.plain)
                .help("Open the page of this status in the browser")
        } else {
            rowLabel(check, trailing: nil)
        }
    }

    private func rowLabel(_ check: Check, trailing: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: check.state.systemImage)
                .font(.title3)
                .foregroundStyle(check.state.tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(check.name).fontWeight(.medium).lineLimit(1)
                if let detail = check.detail, !detail.isEmpty {
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text(check.state.title).font(.callout).foregroundStyle(check.state.tint)
            if let duration = DurationText.between(check.startedAt, to: check.completedAt) {
                Text(duration).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            if let trailing {
                Image(systemName: trailing).font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, inset)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func box(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .section(isPlain: isPlain)
    }
}

/// The card around the checks, tinted when something needs attention; nothing in the side column.
private struct ChecksFrame: ViewModifier {
    let isPlain: Bool
    let tint: Color?

    func body(content: Content) -> some View {
        if isPlain {
            content.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content.cardStyle(tint: tint)
        }
    }
}
