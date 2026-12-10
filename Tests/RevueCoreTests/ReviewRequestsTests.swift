import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct ReviewRequestsTests {
    private let fileURL = FileManager.default.temporaryDirectory.appending(path: "revue-tests-\(UUID().uuidString)/review-requests.json")
    private let account = Account(login: "octo", name: nil, avatarURL: nil, apiBaseURL: GitHubClient.defaultBaseURL, tokenKind: .classic)

    private func search(_ numbers: [Int]) -> StubTransport.Reply {
        let items = numbers.map {
            """
            {"number": \($0), "title": "Change \($0)", "state": "open", "user": {"login": "ann"}, "labels": [],
             "updated_at": "2026-12-02T10:00:00Z", "repository_url": "https://api.github.com/repos/acme/site", "pull_request": {"merged_at": null}}
            """
        }
        return .init(body: #"{"total_count": \#(numbers.count), "items": [\#(items.joined(separator: ","))]}"#)
    }

    private func pull(_ number: Int, author: String? = "ann") -> PullRequestSummary {
        PullRequestSummary(ref: PullRequestRef(repository: "acme/site", number: number), title: "Change \(number)", status: .open,
                           author: author.map { Owner(login: $0) }, updatedAt: Date(timeIntervalSince1970: 0))
    }

    @Test func theFirstLookIsNotNewsAndLaterOnesReportOnlyWhatAppeared() async throws {
        let transport = StubTransport(sequences: ["/search/issues": [search([1, 2]), search([1, 2]), search([2, 3]), search([1, 2, 3])]])
        let client = GitHubClient(token: "t", transport: transport)
        let watcher = ReviewRequestWatcher(archive: .init(fileURL: fileURL))

        #expect(watcher.waiting.isEmpty)
        #expect(await watcher.check(accounts: [account]) { _ in client }.isEmpty)
        #expect(watcher.waiting[account.id] == .init(count: 2, hasMore: false) && watcher.waiting[account.id]?.text == "2")
        #expect(await watcher.check(accounts: [account]) { _ in client }.isEmpty)
        let news = await watcher.check(accounts: [account]) { _ in client }
        #expect(news.map(\.account) == [account] && news.first?.pullRequests.map(\.ref.number) == [3])
        #expect(watcher.error == nil)
        let query = try #require(transport.requests.first?.url?.query(percentEncoded: false))
        #expect(query.contains("review-requested:@me"))

        // What was seen survives a restart, and a request that left the queue and came back is news again.
        let reopened = ReviewRequestWatcher(archive: .init(fileURL: fileURL))
        #expect(await reopened.check(accounts: [account]) { _ in client }.first?.pullRequests.map(\.ref.number) == [1])
    }

    @Test func aFailedLookKeepsWhatWasSeenAndShowsTheError() async {
        let transport = StubTransport(sequences: ["/search/issues": [search([1]), .init(status: 401, body: #"{"message": "Bad credentials"}"#), search([1, 2])]])
        let client = GitHubClient(token: "t", transport: transport)
        let watcher = ReviewRequestWatcher(archive: .init(fileURL: fileURL))

        _ = await watcher.check(accounts: [account]) { _ in client }
        #expect(await watcher.check(accounts: [account]) { _ in client }.isEmpty)
        #expect(watcher.error as? GitHubError == .unauthorized)
        // A count from before the failure is not shown as current.
        #expect(watcher.waiting[account.id] == nil)
        #expect(await watcher.check(accounts: [account]) { _ in client }.first?.pullRequests.map(\.ref.number) == [2])
        #expect(watcher.error == nil)

        #expect(await watcher.check(accounts: [account]) { _ in throw AccountStoreError.missingToken }.isEmpty)
        #expect(watcher.error as? AccountStoreError == .missingToken)
    }

    @Test func aQueueLongerThanOnePageIsCountedAsAtLeastThatManyAndARemovedAccountIsForgotten() async {
        let next = #"<https://api.github.com/search/issues?page=2>; rel="next""#
        var reply = search([1, 2, 3])
        reply.headers["Link"] = next
        let client = GitHubClient(token: "t", transport: StubTransport(replies: ["/search/issues": reply]))
        let watcher = ReviewRequestWatcher(archive: .init(fileURL: fileURL))

        _ = await watcher.check(accounts: [account]) { _ in client }
        #expect(watcher.waiting[account.id]?.text == "3+")
        _ = await watcher.check(accounts: []) { _ in client }
        #expect(watcher.waiting.isEmpty)
    }

    @Test func aFewRequestsGetABannerEachAndManyGetOne() {
        let few = ReviewRequests.messages(for: ReviewRequestNews(account: account, pullRequests: [pull(1), pull(2, author: nil)]))
        #expect(few.map(\.ref) == [PullRequestRef(repository: "acme/site", number: 1), PullRequestRef(repository: "acme/site", number: 2)])
        #expect(few.first?.subtitle == "acme/site#1" && few.first?.body == "Change 1, by ann" && few.last?.body == "Change 2")
        #expect(Set(few.map(\.id)).count == 2 && few.allSatisfy { $0.account == account.id })

        let many = ReviewRequests.messages(for: ReviewRequestNews(account: account, pullRequests: (1...4).map { pull($0) }))
        #expect(many.count == 1 && many.first?.ref == nil)
        #expect(many.first?.title == "4 pull requests are waiting for your review" && many.first?.subtitle == "octo")

        #expect(ReviewRequests.fresh([pull(1)], seen: nil).isEmpty)
        #expect(ReviewRequests.fresh([pull(1)], seen: []).map(\.ref.number) == [1])
        #expect(ReviewRequests.fresh([pull(1)], seen: ["acme/site#1"]).isEmpty)
    }
}
