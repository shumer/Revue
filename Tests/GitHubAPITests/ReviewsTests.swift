import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct ReviewsTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)

    private func body(_ request: URLRequest?) throws -> [String: Any] {
        let data = try #require(request?.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func listsChangedFilesWithAndWithoutPatch() async throws {
        let json = """
        [{"filename": "a.swift", "status": "modified", "additions": 2, "deletions": 1, "patch": "@@ -1 +1,2 @@\\n-a\\n+b\\n+c",
          "blob_url": "https://github.com/octo/revue/blob/abc/a.swift"},
         {"filename": "logo.png", "status": "renamed", "additions": 0, "deletions": 0, "previous_filename": "old.png"}]
        """
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7/files": .init(body: json)])
        let page = try await GitHubClient(token: "t", transport: transport).files(of: ref, page: 1)

        #expect(page.items.map(\.filename) == ["a.swift", "logo.png"])
        #expect(page.items[0].patch?.hasPrefix("@@") == true)
        #expect(page.items[1].patch == nil && page.items[1].previousFilename == "old.png")
    }

    @Test func readsThreadsThroughGraphQLAndFollowsTheCursor() async throws {
        let json = """
        {"data": {"repository": {"pullRequest": {"reviewThreads": {"pageInfo": {"hasNextPage": true, "endCursor": "c1"}, "nodes": [
          {"id": "T1", "isResolved": false, "isOutdated": true, "path": "a.swift", "line": null, "diffSide": "LEFT",
           "viewerCanResolve": true, "viewerCanUnresolve": false,
           "comments": {"nodes": [{"databaseId": 11, "body": "Why?", "createdAt": "2026-12-01T10:00:00Z",
             "url": "https://github.com/octo/revue/pull/7#discussion_r11", "author": null}]}}]}}}}}
        """
        let transport = StubTransport(replies: ["/graphql": .init(body: json)])
        let result = try await GitHubClient(token: "t", transport: transport).reviewThreads(of: ref, after: nil)

        #expect(result.next == "c1")
        #expect(result.threads.first?.line == nil && result.threads.first?.diffSide == .left)
        #expect(result.threads.first?.replies.first?.databaseId == 11)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        let variables = try #require(try body(request)["variables"] as? [String: Any])
        #expect(variables["owner"] as? String == "octo" && variables["name"] as? String == "revue" && variables["number"] as? Int == 7)
    }

    @Test func graphQLFailuresAreErrors() async {
        let transport = StubTransport(sequences: ["/graphql": [
            .init(body: #"{"data": null, "errors": [{"message": "Resource not accessible by personal access token"}]}"#),
            .init(body: #"{"data": {"repository": null}}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        await #expect(throws: GitHubError.graphQL(message: "Resource not accessible by personal access token")) {
            try await client.reviewThreads(of: ref, after: nil)
        }
        await #expect(throws: GitHubError.http(status: 404, message: nil)) {
            try await client.reviewThreads(of: ref, after: nil)
        }
    }

    @Test func enterpriseServerGraphQLLivesBesideRest() {
        let client = GitHubClient(baseURL: URL(string: "https://ghe.example.com/api/v3")!, token: "t", transport: StubTransport(replies: [:]))
        #expect(client.graphQLBaseURL.absoluteString == "https://ghe.example.com/api/")
        #expect(GitHubClient(token: "t", transport: StubTransport(replies: [:])).graphQLBaseURL == GitHubClient.defaultBaseURL)
    }

    @Test func submitsReviewWithCommentsInSnakeCase() async throws {
        let reply = #"{"id": 5, "user": {"login": "octo"}, "body": "", "state": "APPROVED", "submitted_at": "2026-12-01T10:00:00Z", "html_url": "https://github.com/r/5"}"#
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7/reviews": .init(body: reply)])
        let draft = ReviewCommentDraft(path: "a.swift", line: 3, side: .left, body: "Typo")
        let review = try await GitHubClient(token: "t", transport: transport)
            .submitReview(of: ref, commitID: "abc", event: .approve, body: "", comments: [draft])

        #expect(review.state == "APPROVED")
        let sent = try body(transport.requests.first)
        #expect(sent["commit_id"] as? String == "abc" && sent["event"] as? String == "APPROVE")
        #expect(sent["body"] == nil)
        let comment = try #require((sent["comments"] as? [[String: Any]])?.first)
        #expect(comment["path"] as? String == "a.swift" && comment["line"] as? Int == 3 && comment["side"] as? String == "LEFT")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func refusedReviewCarriesGitHubsReason() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7/reviews":
            .init(status: 422, body: #"{"message": "Can not approve your own pull request"}"#)])
        await #expect(throws: GitHubError.http(status: 422, message: "Can not approve your own pull request")) {
            try await GitHubClient(token: "t", transport: transport).submitReview(of: ref, commitID: "abc", event: .approve, body: "", comments: [])
        }
    }

    @Test func repliesAndResolves() async throws {
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/pulls/7/comments/11/replies": [.init(status: 201, body: #"{"id": 12}"#)],
            "/graphql": [.init(body: #"{"data": {"change": {"thread": {"isResolved": true}}}}"#), .init(body: #"{"data": {"change": null}}"#)]
        ])
        let client = GitHubClient(token: "t", transport: transport)
        try await client.reply(to: 11, in: ref, body: "Done")
        #expect(try body(transport.requests.last)["body"] as? String == "Done")

        #expect(try await client.setResolved(true, threadID: "T1"))
        #expect((try body(transport.requests.last)["query"] as? String)?.contains("resolveReviewThread") == true)
        await #expect(throws: GitHubError.invalidResponse) { try await client.setResolved(false, threadID: "T1") }
        #expect((try body(transport.requests.last)["query"] as? String)?.contains("unresolveReviewThread") == true)
    }

    @Test func readsWhereCopilotStandsAsAReviewer() async throws {
        func answer(settings: String, reviewers: String) -> StubTransport.Reply {
            .init(body: #"{"data": {"repository": {"repositoryCopilotCodeReviewSettings": \#(settings), "pullRequest": {"reviewRequests": {"nodes": [\#(reviewers)]}}}}}"#)
        }
        let transport = StubTransport(sequences: ["/graphql": [
            // A person asked comes without a login here, because only a bot's login is asked for.
            answer(settings: #"{"availableReviewEfforts": ["ADAPTIVE", "LITE", "TURBO", "MAX"], "reviewEffort": {"effective": "LITE"}}"#,
                   reviewers: #"{"requestedReviewer": {}}, {"requestedReviewer": {"login": "copilot-pull-request-reviewer"}}, {"requestedReviewer": null}"#),
            answer(settings: "null", reviewers: #"{"requestedReviewer": {"login": "dependabot"}}"#),
            .init(body: #"{"data": {"repository": {"repositoryCopilotCodeReviewSettings": null, "pullRequest": null}}}"#),
            .init(body: #"{"data": null, "errors": [{"message": "Field 'repositoryCopilotCodeReviewSettings' doesn't exist on type 'Repository'"}]}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)

        // An effort this app does not know is left out.
        #expect(try await client.copilotReview(of: ref) == CopilotReview(isRequested: true, efforts: [.adaptive, .lite, .max], defaultEffort: .lite))
        let variables = try #require(try body(transport.requests.last)["variables"] as? [String: Any])
        #expect(variables["owner"] as? String == "octo" && variables["name"] as? String == "revue" && variables["number"] as? Int == 7)
        #expect(try await client.copilotReview(of: ref) == CopilotReview(isRequested: false, efforts: [], defaultEffort: nil))
        await #expect(throws: GitHubError.http(status: 404, message: nil)) { try await client.copilotReview(of: ref) }
        await #expect(throws: GitHubError.graphQL(message: "Field 'repositoryCopilotCodeReviewSettings' doesn't exist on type 'Repository'")) {
            try await client.copilotReview(of: ref)
        }
    }

    @Test func asksCopilotForAReviewAndReportsARefusal() async throws {
        let transport = StubTransport(sequences: ["/graphql": [
            .init(body: #"{"data": {"request": {"success": true, "failureReason": null}}}"#),
            .init(body: #"{"data": {"request": {"success": false, "failureReason": "NO_QUOTA_REMAINING"}}}"#),
            .init(body: #"{"data": {"request": {"success": false, "failureReason": "APP_NOT_INSTALLED"}}}"#),
            .init(body: #"{"data": {"request": null}}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)

        try await client.requestCopilotReview(pullRequestID: "PR_7", effort: .balanced)
        let sent = try body(transport.requests.last)
        #expect((sent["query"] as? String)?.contains("requestCopilotCodeReview") == true)
        let variables = try #require(sent["variables"] as? [String: Any])
        #expect(variables["id"] as? String == "PR_7" && variables["effort"] as? String == "BALANCED")

        await #expect(throws: CopilotReviewRefusal(reason: "NO_QUOTA_REMAINING")) { try await client.requestCopilotReview(pullRequestID: "PR_7", effort: .lite) }
        #expect(!CopilotReviewRefusal(reason: "NO_QUOTA_REMAINING").isForRepository && !CopilotReviewRefusal(reason: nil).isForRepository)
        await #expect(throws: CopilotReviewRefusal(reason: "APP_NOT_INSTALLED")) { try await client.requestCopilotReview(pullRequestID: "PR_7", effort: .max) }
        #expect(CopilotReviewRefusal(reason: "APP_NOT_INSTALLED").isForRepository && CopilotReviewRefusal(reason: "REPOSITORY_INELIGIBLE").isForRepository)
        await #expect(throws: GitHubError.invalidResponse) { try await client.requestCopilotReview(pullRequestID: "PR_7", effort: .adaptive) }
    }
}
