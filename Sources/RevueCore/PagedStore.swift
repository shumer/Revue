import GitHubAPI
import Observation

/// One page at a time of any list from GitHub, with a query that can change.
/// Every paged screen uses this, so the stale-answer guard and the page arithmetic exist once.
@MainActor
@Observable
public final class PagedStore<Query: Equatable & Sendable, Item: Sendable> {
    public typealias Loader = @Sendable (_ query: Query, _ page: Int) async throws -> Page<Item>

    public private(set) var query: Query
    public private(set) var items: [Item] = []
    public private(set) var state: Loadable<Void> = .idle
    /// The page on screen, starting at 1.
    public private(set) var page = 1
    public private(set) var pageCount = 1

    private let loader: Loader

    public init(query: Query, loader: @escaping Loader) {
        self.query = query
        self.loader = loader
    }

    /// Starts over from the first page with a new query.
    public func load(_ query: Query) async {
        self.query = query
        await load(page: 1)
    }

    public func go(toPage page: Int) async {
        guard page != self.page, (1...pageCount).contains(page) else { return }
        await load(page: page)
    }

    public func reload() async {
        await load(page: page)
    }

    /// Reads the page on screen again without showing that it loads: the rows change in place.
    /// For a list that is looked at again on a timer. Does nothing before the first load, while one
    /// is on its way and after a failure, which the person sees and retries.
    public func refresh() async {
        guard state.value != nil, !state.isLoading else { return }
        let query = query, page = page
        // Losing this error is right: the list on screen stays as it is, nobody asked for this read,
        // and the next load the person starts shows the failure.
        guard let result = try? await loader(query, page) else { return }
        // The person moved on while this was on its way; what they asked for wins.
        guard query == self.query, page == self.page, !state.isLoading else { return }
        items = result.items
        pageCount = max(result.pageCount ?? page, page)
    }

    private func load(page: Int) async {
        let query = query
        self.page = page
        state = .loading
        do {
            let result = try await loader(query, page)
            // A newer request started while this one was on its way.
            guard query == self.query, page == self.page else { return }
            items = result.items
            pageCount = max(result.pageCount ?? page, page)
            state = .loaded(())
        } catch {
            guard query == self.query, page == self.page else { return }
            items = []
            state = .failed(error)
        }
    }
}

/// What the "All repositories" screen asks for.
public struct RepositoryQuery: Equatable, Sendable {
    public var scope: RepositoryScope
    /// An empty name lists everything, most recently pushed first.
    public var name: String

    public init(scope: RepositoryScope, name: String = "") {
        self.scope = scope
        self.name = name
    }
}

extension PagedStore where Query == RepositoryQuery, Item == Repository {
    public convenience init(scope: RepositoryScope, client: GitHubClient) {
        self.init(query: RepositoryQuery(scope: scope)) { query, page in
            let name = query.name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty
                ? try await client.repositories(of: query.scope, page: page)
                : try await client.searchRepositories(in: query.scope, name: name, page: page)
        }
    }
}

/// Which pull requests a list shows.
public enum PullRequestQuery: Equatable, Sendable {
    case repository(String, PullRequestFilter)
    /// Open pull requests that wait for the user's review, across repositories.
    case reviewRequested
    /// Open pull requests the user opened, across repositories.
    case authored

    var searchText: String? {
        switch self {
        case .repository: nil
        case .reviewRequested: "is:open review-requested:@me archived:false"
        case .authored: "is:open author:@me archived:false"
        }
    }
}

extension PullRequestQuery {
    /// One page of this list, with the checks and the review of every row.
    /// The only place that maps a query to its endpoint.
    public func page(_ page: Int, client: GitHubClient) async throws -> Page<PullRequestSummary> {
        let result = switch self {
        case .repository(let repository, let filter):
            try await client.pullRequests(in: repository, filter: filter, page: page)
        case .reviewRequested, .authored:
            try await client.searchPullRequests(searchText ?? "", page: page)
        }
        // The list is worth showing without its marks, so a failure here only leaves them out.
        guard let signals = try? await client.signals(ofPullRequests: result.items.compactMap(\.nodeID)) else { return result }
        let items = result.items.map { item in
            var item = item
            item.signals = item.nodeID.flatMap { signals[$0] }
            return item
        }
        return Page(items: items, hasNext: result.hasNext, pageCount: result.pageCount)
    }
}

extension PagedStore where Query == PullRequestQuery, Item == PullRequestSummary {
    public convenience init(query: PullRequestQuery, client: GitHubClient) {
        self.init(query: query) { query, page in try await query.page(page, client: client) }
    }
}
