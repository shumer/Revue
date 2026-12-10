import GitHubAPI
import RevueCore
import SwiftUI

/// Every repository of one owner, with a search by name that runs on GitHub.
struct AllRepositoriesView: View {
    @ViewState private var store: PagedStore<RepositoryQuery, Repository>
    @ViewState private var search = ""
    private let repositoryList: RepositoryListStore

    init(scope: RepositoryScope, client: GitHubClient, repositoryList: RepositoryListStore) {
        _store = ViewState(initialValue: PagedStore(scope: scope, client: client))
        self.repositoryList = repositoryList
    }

    var body: some View {
        PagedList(store: store, emptyText: search.isEmpty ? "No repositories here." : "No repository name contains this text.") { repository in
            NavigationLink(value: Route.repository(repository)) {
                row(repository)
            }
            .contextMenu { RepositoryMenu(repository: repository, repositoryList: repositoryList) }
        }
        .navigationTitle("All repositories")
        .navigationSubtitle(store.query.scope.login)
        .searchable(text: $search, prompt: "Search by name")
        .toolbar {
            ToolbarItem { scopePicker }
            ToolbarItem { ReloadButton { await store.reload() } }
        }
        .task(id: search) {
            // Wait for a pause in typing: the search endpoint allows 30 requests a minute.
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            await store.load(RepositoryQuery(scope: store.query.scope, name: search))
        }
    }

    private func row(_ repository: Repository) -> some View {
        HStack(spacing: 10) {
            RepositoryRow(repository: repository, showsOwner: false)
            if let description = repository.description, !description.isEmpty {
                Text(description)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let pushedAt = repository.pushedAt {
                RelativeDateText(date: pushedAt)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            StarButton(repository: repository, repositoryList: repositoryList)
                .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }

    private var scopePicker: some View {
        Picker("Owner", selection: Binding(get: { store.query.scope.login }, set: { login in
            guard let scope = repositoryList.scopes.first(where: { $0.login == login }) else { return }
            // The same choice as the owner menu of the sidebar, so the two never disagree.
            // The screen is rebuilt for the new owner.
            Task { await repositoryList.select(scope: scope) }
        })) {
            // The owner on screen may not be in the list yet while organizations are loading.
            if !repositoryList.scopes.contains(where: { $0.login == store.query.scope.login }) {
                Text(store.query.scope.login).tag(store.query.scope.login)
            }
            ForEach(repositoryList.scopes, id: \.login) { scope in
                Text(scope.login).tag(scope.login)
            }
        }
        .pickerStyle(.menu)
        .help("Owner of the repositories")
    }
}
