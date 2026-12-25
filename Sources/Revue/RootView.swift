import GitHubAPI
import RevueCore
import SwiftUI

enum SidebarItem: Hashable {
    case reviewQueue
    case myPullRequests
    case repository(Repository)
    case allRepositories

    var title: LocalizedStringKey {
        switch self {
        case .reviewQueue: "Waiting for review"
        case .myPullRequests: "My pull requests"
        case .repository: "Repository"
        case .allRepositories: "All repositories"
        }
    }

    var systemImage: String {
        switch self {
        case .reviewQueue: "eye"
        case .myPullRequests: "arrow.triangle.pull"
        case .repository: "book.closed"
        case .allRepositories: "square.grid.2x2"
        }
    }
}

struct RootView: View {
    @Environment(AccountStore.self) private var store
    @Environment(ReviewRequestNotifier.self) private var notifier
    @Environment(AppCommands.self) private var commands
    @ViewState private var repositoryList = RepositoryListStore()
    @ViewState private var selection: SidebarItem?
    @ViewState private var isAddingAccount = false
    /// What is pushed on top of the sidebar selection: a repository, a pull request.
    @ViewState private var path: [Route] = []
    /// Bumped when the selected sidebar item is clicked again, so its screen returns to its starting state.
    @ViewState private var homeSignal = 0

    var body: some View {
        Group {
            if store.accounts.isEmpty {
                AddAccountView(isOnboarding: true)
            } else {
                NavigationSplitView {
                    SidebarView(repositoryList: repositoryList, selection: $selection, isAddingAccount: $isAddingAccount, reload: reload) {
                        path = []
                        homeSignal += 1
                    }
                        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 380)
                } detail: {
                    NavigationStack(path: $path) {
                        detail
                            .navigationDestination(for: Route.self, destination: destination)
                            .environment(\.openRoute, OpenRoute { path.append($0) })
                    }
                }
            }
        }
        .sheet(isPresented: $isAddingAccount) {
            AddAccountView(isOnboarding: false)
        }
        .sheet(isPresented: Bindable(commands).isQuickOpenShown) {
            if let client {
                QuickOpenView(store: QuickOpenStore(known: knownRepositories, scopes: searchScopes,
                                                    currentRepository: currentRepository, client: client)) { target in
                    switch target {
                    case .repository(let repository): path = [.repository(repository)]
                    case .pullRequest(let ref): path = [.pullRequest(ref)]
                    }
                }
            }
        }
        .onChange(of: commands.backSignal) { if !path.isEmpty { path.removeLast() } }
        .task(id: store.selectedID) {
            selection = nil
            await reload()
            // The account was switched for a clicked notification; its target can be shown now.
            showNotificationTarget()
        }
        .onChange(of: selection) { path = [] }
        .onChange(of: notifier.opened, initial: true) { showNotificationTarget() }
    }

    /// Shows what a clicked notification points at. For another account it switches first and is
    /// called again once that account has loaded.
    private func showNotificationTarget() {
        guard let target = notifier.opened else { return }
        guard target.account == store.selectedID else {
            // An account that was removed since the banner was posted has nothing to show.
            if store.accounts.contains(where: { $0.id == target.account }) { store.select(target.account) } else { notifier.opened = nil }
            return
        }
        notifier.opened = nil
        if let ref = target.ref {
            path = [.pullRequest(ref)]
        } else {
            selection = .reviewQueue
        }
    }

    private func reload() async {
        guard let account = store.selected else { return }
        do {
            await repositoryList.load(account: account, client: try store.client(for: account))
        } catch {
            repositoryList.fail(account: account, error: error)
        }
    }

    /// What quick open lists before GitHub answers: the starred repositories, then the recent ones.
    private var knownRepositories: [Repository] {
        repositoryList.starred + (repositoryList.recent.value ?? [])
    }

    /// The owners quick open searches, the one shown in the sidebar first.
    private var searchScopes: [RepositoryScope] {
        guard let selected = repositoryList.selectedScope else { return repositoryList.scopes }
        return [selected] + repositoryList.scopes.filter { $0 != selected }
    }

    /// The repository on screen, which is what "#12" in quick open refers to.
    private var currentRepository: String? {
        switch path.last {
        case .repository(let repository): return repository.fullName
        case .pullRequest(let ref): return ref.repository
        case .commit(let ref): return ref.repository
        case .check(let ref): return ref.repository
        case .release(let route): return route.repository.fullName
        case nil:
            if case .repository(let repository) = selection { return repository.fullName }
            return nil
        }
    }

    /// Nil when the token is missing; the sidebar already shows that error.
    private var client: GitHubClient? {
        store.selected.flatMap { try? store.client(for: $0) }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        if let client {
            switch route {
            case .repository(let repository):
                RepositoryView(repository: repository, client: client, repositoryList: repositoryList)
            case .pullRequest(let ref):
                PullRequestView(ref: ref, viewer: store.selected?.login, client: client)
            case .commit(let ref):
                CommitView(ref: ref, client: client)
            case .check(let ref):
                CheckView(ref: ref, client: client)
            case .release(let route):
                ReleaseView(release: route.release, repository: route.repository, branches: route.branches, client: client)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .repository(let repository):
            if let client {
                RepositoryView(repository: repository, client: client, repositoryList: repositoryList, homeSignal: homeSignal)
                    .id(repository.id)
            }
        case .allRepositories:
            if let client, let scope = repositoryList.selectedScope {
                AllRepositoriesView(scope: scope, client: client, repositoryList: repositoryList)
                    .id(scope)
            }
        case .reviewQueue:
            if let client {
                PullRequestQueueView(query: .reviewRequested, title: SidebarItem.reviewQueue.title, client: client)
                    .id(SidebarItem.reviewQueue)
            }
        case .myPullRequests:
            if let client {
                PullRequestQueueView(query: .authored, title: SidebarItem.myPullRequests.title, client: client)
                    .id(SidebarItem.myPullRequests)
            }
        case nil:
            if let account = store.selected {
                AccountOverviewView(account: account)
            }
        }
    }
}

struct SidebarView: View {
    @Environment(AccountStore.self) private var store
    let repositoryList: RepositoryListStore
    @Binding var selection: SidebarItem?
    @Binding var isAddingAccount: Bool
    let reload: () async -> Void
    /// Called when the selected row is clicked again: back to the first screen of that item.
    let showRoot: () -> Void
    @Environment(UpdateStore.self) private var updates
    @Environment(ReviewRequestWatcher.self) private var watcher

    var body: some View {
        List(selection: $selection) {
            Section("Work") {
                row(.reviewQueue) {
                    Label(SidebarItem.reviewQueue.title, systemImage: SidebarItem.reviewQueue.systemImage)
                        // The number a reviewer opens the app for, from the look the watcher takes every few minutes.
                        // Set on the label: on the row itself it leaves the row unselectable.
                        .badge(waiting.map { Text($0.text) })
                }
                row(.myPullRequests) { Label(SidebarItem.myPullRequests.title, systemImage: SidebarItem.myPullRequests.systemImage) }
            }
            if !repositoryList.starred.isEmpty {
                Section("Starred") {
                    ForEach(repositoryList.starred) { repository in
                        row(.repository(repository)) { RepositoryRow(repository: repository, showsOwner: true) }
                            .contextMenu { RepositoryMenu(repository: repository, repositoryList: repositoryList) }
                    }
                }
            }
            Section("Repositories") {
                scopeMenu
                    .selectionDisabled()
                recentRows
                row(.allRepositories) {
                    Label(SidebarItem.allRepositories.title, systemImage: SidebarItem.allRepositories.systemImage)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            accountMenu
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // The settings are also in the application menu, but that is not where anyone looks first.
            // An update is installed there too, with a click that names it.
            SettingsLink {
                Group {
                    if let update = updates.available {
                        Label("Version \(update.version.description) is available", systemImage: "arrow.down.circle.fill")
                            .foregroundStyle(.tint)
                    } else {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    /// How many pull requests wait for the selected account. Nil before the first look and for an empty queue.
    private var waiting: ReviewRequestWatcher.Waiting? {
        guard let id = store.selectedID, let waiting = watcher.waiting[id], waiting.count > 0 else { return nil }
        return waiting
    }

    /// A selectable row. The list reports only a change of selection, so a click on the row that is
    /// already selected is caught here; without it there is no way back from a pushed screen except Back.
    private func row(_ item: SidebarItem, @ViewBuilder content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                if selection == item { showRoot() }
            })
            .tag(item)
    }

    @ViewBuilder
    private var recentRows: some View {
        switch repositoryList.recent {
        case .idle, .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .selectionDisabled()
        case .failed(let error):
            VStack(alignment: .leading, spacing: 6) {
                Text(ErrorText.describe(error))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Try again") { Task { await reload() } }
            }
            .selectionDisabled()
        case .loaded(let repositories):
            // A starred repository already has its row above; two rows with one tag would both highlight.
            ForEach(repositories.filter { !repositoryList.isStarred($0) }) { repository in
                row(.repository(repository)) { RepositoryRow(repository: repository, showsOwner: false) }
                    .contextMenu { RepositoryMenu(repository: repository, repositoryList: repositoryList) }
            }
            if repositories.isEmpty {
                Text("No repositories here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
        }
    }

    private var scopeMenu: some View {
        Menu {
            ForEach(repositoryList.scopes, id: \.login) { scope in
                Button {
                    if selection == .allRepositories { selection = nil }
                    Task { await repositoryList.select(scope: scope) }
                } label: {
                    if scope.login == repositoryList.selectedScope?.login {
                        Label(scope.login, systemImage: "checkmark")
                    } else {
                        Text(scope.login)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: repositoryList.selectedScope?.kind == .organization ? "building.2" : "person")
                Text(repositoryList.selectedScope?.login ?? "")
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Whose repositories to show: yours or an organization's. The ten most recently pushed are listed.")
    }

    private var accountMenu: some View {
        Menu {
            ForEach(store.accounts) { account in
                Button {
                    store.select(account.id)
                } label: {
                    if account.id == store.selectedID {
                        Label(account.login, systemImage: "checkmark")
                    } else {
                        Text(account.login)
                    }
                }
            }
            Divider()
            Button("Reload") { Task { await reload() } }
            Button("Add account") { isAddingAccount = true }
            SettingsLink { Text("Settings...") }
        } label: {
            HStack(spacing: 8) {
                AvatarView(url: store.selected?.avatarURL, size: 22)
                Text(store.selected?.login ?? "")
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

/// Context menu shared by every place a repository is listed.
struct RepositoryMenu: View {
    let repository: Repository
    let repositoryList: RepositoryListStore

    var body: some View {
        Button(repositoryList.isStarred(repository) ? "Unstar" : "Star") {
            repositoryList.toggleStarOrBeep(repository)
        }
        Link("Open on GitHub", destination: repository.htmlUrl)
    }
}

/// Stars a repository for the "Starred" section of the sidebar. Kept in the app, not on GitHub.
struct StarButton: View {
    let repository: Repository
    let repositoryList: RepositoryListStore

    var body: some View {
        let isStarred = repositoryList.isStarred(repository)
        Button(isStarred ? "Unstar" : "Star", systemImage: isStarred ? "star.fill" : "star") {
            repositoryList.toggleStarOrBeep(repository)
        }
        .labelStyle(.iconOnly)
        .foregroundStyle(isStarred ? Color.starred : Color.secondary)
        .help(isStarred ? "Remove from Starred" : "Add to Starred in the sidebar")
    }
}

extension RepositoryListStore {
    func toggleStarOrBeep(_ repository: Repository) {
        do {
            try toggleStar(repository)
        } catch {
            // The star still applies for this session; only saving it failed.
            NSSound.beep()
        }
    }
}

struct RepositoryRow: View {
    let repository: Repository
    let showsOwner: Bool

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(repository.name)
                        .lineLimit(1)
                    // A quiet mark after the name: in an organization where everything is private
                    // a lock as the icon of every row tells nothing.
                    if repository.isPrivate {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .help("Private")
                            .accessibilityLabel("Private")
                    }
                }
                if showsOwner {
                    Text(repository.owner.login)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } icon: {
            Image(systemName: repository.fork ? "arrow.triangle.branch" : "book.closed")
        }
        .opacity(repository.archived ? 0.6 : 1)
    }
}
