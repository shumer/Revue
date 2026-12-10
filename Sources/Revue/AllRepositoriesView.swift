import GitHubAPI
import RevueCore
import SwiftUI

/// Every repository of one owner, with a search by name that runs on GitHub.
struct AllRepositoriesView: View {
    @ViewState private var searchStore: RepositorySearchStore
    @ViewState private var search = ""
    @ViewState private var path: [Repository] = []
    private let client: GitHubClient
    private let repositoryList: RepositoryListStore

    init(scope: RepositoryScope, client: GitHubClient, repositoryList: RepositoryListStore) {
        _searchStore = ViewState(initialValue: RepositorySearchStore(scope: scope, client: client))
        self.client = client
        self.repositoryList = repositoryList
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(searchStore.repositories) { repository in
                    NavigationLink(value: repository) {
                        row(repository)
                    }
                    .contextMenu { RepositoryMenu(repository: repository, repositoryList: repositoryList) }
                }
                status
            }
            // The previous page stays on screen while the next one loads; dim it so it does not look current.
            .opacity(searchStore.state.isLoading ? 0.5 : 1)
            .safeAreaInset(edge: .bottom, spacing: 0) { pager }
            .navigationTitle("All repositories")
            .navigationSubtitle(searchStore.scope.login)
            .searchable(text: $search, prompt: "Search by name")
            .toolbar {
                ToolbarItem { scopePicker }
            }
            .navigationDestination(for: Repository.self) { repository in
                RepositoryView(repository: repository, client: client, repositoryList: repositoryList)
            }
        }
        .task(id: search) {
            // Wait for a pause in typing: the search endpoint allows 30 requests a minute.
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            await searchStore.search(search)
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
                Text(pushedAt.formatted(.relative(presentation: .named)))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            StarButton(repository: repository, repositoryList: repositoryList)
                .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }

    private var scopePicker: some View {
        Picker("Owner", selection: Binding(get: { searchStore.scope.login }, set: { login in
            guard let scope = repositoryList.scopes.first(where: { $0.login == login }) else { return }
            Task { await searchStore.select(scope: scope) }
        })) {
            // The owner on screen may not be in the list yet while organizations are loading.
            if !repositoryList.scopes.contains(where: { $0.login == searchStore.scope.login }) {
                Text(searchStore.scope.login).tag(searchStore.scope.login)
            }
            ForEach(repositoryList.scopes, id: \.login) { scope in
                Text(scope.login).tag(scope.login)
            }
        }
        .pickerStyle(.menu)
        .help("Owner of the repositories")
    }

    private var pager: some View {
        HStack(spacing: 12) {
            Button("Previous", systemImage: "chevron.left") { Task { await searchStore.go(toPage: searchStore.page - 1) } }
                .disabled(searchStore.page <= 1)
            Text("Page \(searchStore.page) of \(searchStore.pageCount)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Next", systemImage: "chevron.right") { Task { await searchStore.go(toPage: searchStore.page + 1) } }
                .disabled(searchStore.page >= searchStore.pageCount)
        }
        .overlay(alignment: .trailing) {
            if searchStore.state.isLoading { ProgressView().controlSize(.small) }
        }
        .labelStyle(.iconOnly)
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    @ViewBuilder
    private var status: some View {
        if let error = searchStore.state.error {
            ErrorStateView(error: error) { await searchStore.reload() }
        } else if searchStore.repositories.isEmpty, !searchStore.state.isLoading {
            Text(search.isEmpty ? "No repositories here." : "No repository name contains this text.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }
}
