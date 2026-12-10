import Foundation
import GitHubAPI
import Observation

/// What the app remembers for one account between launches.
public struct AccountPreferences: Codable, Equatable, Sendable {
    public var starred: [Repository] = []
    /// Login of the owner whose repositories were shown last.
    public var scopeLogin: String?

    public init(starred: [Repository] = [], scopeLogin: String? = nil) {
        self.starred = starred
        self.scopeLogin = scopeLogin
    }

    /// A file written by an older build may lack a key; that must not discard the rest.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        starred = try container.decodeIfPresent([Repository].self, forKey: .starred) ?? []
        scopeLogin = try container.decodeIfPresent(String.self, forKey: .scopeLogin)
    }
}

/// The sidebar's repositories: who owns them, the few pushed to most recently, and the pinned ones.
/// An account can see thousands of repositories, so the full list is never loaded here.
@MainActor
@Observable
public final class RepositoryListStore {
    public typealias PreferencesArchive = JSONArchive<[String: AccountPreferences]>

    public static let recentCount = 10
    /// Stop after this many pages of organizations.
    static let organizationPageLimit = 5

    /// The user first, then their organizations.
    public private(set) var scopes: [RepositoryScope] = []
    public private(set) var selectedScope: RepositoryScope?
    public private(set) var recent: Loadable<[Repository]> = .idle
    public private(set) var starred: [Repository] = []

    private let archive: PreferencesArchive
    private var preferences: [String: AccountPreferences]
    private var accountID: UUID?
    private var client: GitHubClient?

    public init(archive: PreferencesArchive = .inApplicationSupport("preferences.json")) {
        self.archive = archive
        // Losing pins is not worth blocking the app, so an unreadable file starts empty.
        preferences = (try? archive.load()) ?? [:]
    }

    public func isStarred(_ repository: Repository) -> Bool {
        starred.contains { $0.id == repository.id }
    }

    public func toggleStar(_ repository: Repository) throws {
        if let index = starred.firstIndex(where: { $0.id == repository.id }) {
            starred.remove(at: index)
        } else {
            starred.append(repository)
        }
        try update { $0.starred = starred }
    }

    /// Records a failure that happened before a request could be made, such as a missing token.
    public func fail(account: Account, error: any Error) {
        switchAccount(to: account)
        recent = .failed(error)
    }

    /// Loads the owners of an account and the recent repositories of the remembered owner.
    public func load(account: Account, client: GitHubClient) async {
        switchAccount(to: account)
        self.client = client
        async let organizations = loadOrganizations(client: client)
        await loadRecent()
        let loaded = await organizations
        guard accountID == account.id else { return }
        scopes = [RepositoryScope(kind: .user, login: account.login, avatarUrl: account.avatarURL)] + loaded
        // The remembered owner was only a login until the organizations arrived.
        if let scope = scopes.first(where: { $0.login == selectedScope?.login }) { selectedScope = scope }
    }

    public func select(scope: RepositoryScope) async {
        guard scope != selectedScope else { return }
        selectedScope = scope
        // Remembering the owner is a convenience; failing to save it must not block the switch.
        try? update { $0.scopeLogin = scope.login }
        await loadRecent()
    }

    public func loadRecent() async {
        guard let client, let scope = selectedScope, let accountID else { return }
        if recent.value == nil { recent = .loading }
        do {
            let page = try await client.repositories(of: scope, page: 1, perPage: Self.recentCount)
            guard self.accountID == accountID, selectedScope?.login == scope.login else { return }
            recent = .loaded(page.items)
        } catch {
            guard self.accountID == accountID, selectedScope?.login == scope.login else { return }
            recent = .failed(error)
        }
    }

    private func loadOrganizations(client: GitHubClient) async -> [RepositoryScope] {
        var result: [RepositoryScope] = []
        var page = 1
        // The owner menu is still usable with the user alone, so a failure here only shortens it.
        while page <= Self.organizationPageLimit, let batch = try? await client.organizations(page: page) {
            result += batch.items.map { RepositoryScope(kind: .organization, login: $0.login, avatarUrl: $0.avatarUrl) }
            guard batch.hasNext else { break }
            page += 1
        }
        return result.sorted { $0.login.localizedStandardCompare($1.login) == .orderedAscending }
    }

    private func switchAccount(to account: Account) {
        guard accountID != account.id else { return }
        accountID = account.id
        client = nil
        let stored = preferences[account.id.uuidString] ?? AccountPreferences()
        starred = stored.starred
        let user = RepositoryScope(kind: .user, login: account.login, avatarUrl: account.avatarURL)
        scopes = [user]
        selectedScope = stored.scopeLogin.map { login in
            login == user.login ? user : RepositoryScope(kind: .organization, login: login)
        } ?? user
        recent = .idle
    }

    private func update(_ change: (inout AccountPreferences) -> Void) throws {
        guard let accountID else { return }
        change(&preferences[accountID.uuidString, default: AccountPreferences()])
        try archive.save(preferences)
    }
}
