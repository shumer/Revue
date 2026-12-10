import Foundation
import GitHubAPI

/// Pull requests that started waiting for the review of one account since the last look.
public struct ReviewRequestNews: Equatable, Sendable {
    public let account: Account
    public let pullRequests: [PullRequestSummary]

    public init(account: Account, pullRequests: [PullRequestSummary]) {
        self.account = account
        self.pullRequests = pullRequests
    }
}

/// One banner, and where a click on it leads.
public struct ReviewRequestMessage: Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let body: String
    public let account: UUID
    /// The pull request to open, or nil to open the review queue.
    public let ref: PullRequestRef?
}

public enum ReviewRequests {
    /// How often the queues are read. One search request per account each time.
    public static let interval: Duration = .seconds(5 * 60)
    /// More new pull requests than this at once become one banner instead of a stack of them.
    public static let individualLimit = 3

    public static func key(_ ref: PullRequestRef) -> String {
        "\(ref.repository)#\(ref.number)"
    }

    /// What is new in the queue. Nothing on the first look at an account: everything already waiting
    /// when notifications were turned on is not news.
    public static func fresh(_ current: [PullRequestSummary], seen: [String]?) -> [PullRequestSummary] {
        guard let seen else { return [] }
        let known = Set(seen)
        return current.filter { !known.contains(key($0.ref)) }
    }

    public static func messages(for news: ReviewRequestNews) -> [ReviewRequestMessage] {
        let pulls = news.pullRequests
        guard pulls.count <= individualLimit else {
            return [ReviewRequestMessage(id: "queue-\(news.account.id.uuidString)",
                                         title: "\(pulls.count) pull requests are waiting for your review",
                                         subtitle: news.account.login,
                                         body: pulls.prefix(individualLimit).map { key($0.ref) }.joined(separator: ", ") + " and more",
                                         account: news.account.id, ref: nil)]
        }
        return pulls.map { pull in
            ReviewRequestMessage(id: "\(news.account.id.uuidString)-\(key(pull.ref))",
                                 title: "Review requested",
                                 subtitle: key(pull.ref),
                                 body: pull.author.map { "\(pull.title), by \($0.login)" } ?? pull.title,
                                 account: news.account.id, ref: pull.ref)
        }
    }
}

/// Reads the review queue of every account and says what appeared in it since the last time.
/// What was already seen is kept on disk, so a request that arrived while the app was closed is still news.
@MainActor
@Observable
public final class ReviewRequestWatcher {
    public typealias Archive = JSONArchive<[String: [String]]>

    /// How many pull requests wait for the review of an account, as of the last look.
    public struct Waiting: Equatable, Sendable {
        public let count: Int
        /// The queue is longer than the page that was read.
        public let hasMore: Bool

        /// "3", or "30+" for a queue longer than one page.
        public var text: String { hasMore ? "\(count)+" : String(count) }
    }

    /// By account. An account that was not looked at yet, or whose look failed, has no entry.
    public private(set) var waiting: [UUID: Waiting] = [:]
    /// Why the last look failed, shown on the settings page. Nil after a look that worked.
    public private(set) var error: (any Error)?

    private let archive: Archive
    private var seen: [String: [String]]

    public init(archive: Archive = .inApplicationSupport("review-requests.json")) {
        self.archive = archive
        do {
            seen = try archive.load() ?? [:]
        } catch {
            // Without the record every account gets a first look again, which announces nothing.
            seen = [:]
            self.error = error
        }
    }

    /// Only the first page of each queue is read; a queue longer than that announces what is on it.
    public func check(accounts: [Account], client: (Account) throws -> GitHubClient) async -> [ReviewRequestNews] {
        var news: [ReviewRequestNews] = []
        var failure: (any Error)?
        for account in accounts {
            do {
                let page = try await PullRequestQuery.reviewRequested.page(1, client: try client(account))
                let current = page.items
                waiting[account.id] = Waiting(count: current.count, hasMore: page.hasNext)
                let key = account.id.uuidString
                let fresh = ReviewRequests.fresh(current, seen: seen[key])
                if !fresh.isEmpty { news.append(ReviewRequestNews(account: account, pullRequests: fresh)) }
                seen[key] = current.map { ReviewRequests.key($0.ref) }
            } catch {
                failure = error
                // A number from an earlier look would be shown as current.
                waiting[account.id] = nil
            }
        }
        waiting = waiting.filter { id, _ in accounts.contains { $0.id == id } }
        // Accounts that were removed do not need a record any more.
        let known = Set(accounts.map(\.id.uuidString))
        seen = seen.filter { known.contains($0.key) }
        do {
            try archive.save(seen)
        } catch {
            failure = error
        }
        error = failure
        return news
    }
}
