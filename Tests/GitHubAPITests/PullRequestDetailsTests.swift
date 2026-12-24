import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct PullRequestDetailsTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)

    private func sent(_ request: URLRequest?) throws -> [String: Any] {
        let data = try #require(request?.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func readsTheSideOfAPullRequestInOneRequest() async throws {
        let full = """
            {"data": {"repository": {"pullRequest": {
              "locked": true, "maintainerCanModify": true, "isCrossRepository": true, "viewerDidAuthor": true,
              "viewerCanSubscribe": true, "viewerSubscription": "SUBSCRIBED",
              "milestone": {"number": 3, "title": "2027.1"},
              "assignees": {"nodes": [{"login": "ann", "avatarUrl": "https://avatars.example.com/ann"}]},
              "labels": {"nodes": [{"name": "bug", "color": "d73a4a"}]},
              "participants": {"nodes": [{"login": "octo", "avatarUrl": null}, {"login": "Copilot", "avatarUrl": null}]},
              "closingIssuesReferences": {"nodes": [{"number": 12, "title": "Pager breaks", "url": "https://github.com/octo/revue/issues/12", "state": "OPEN"}]}
            }}}}
            """
        // What GitHub sends for a pull request with nothing set; labels and issues can be null for some tokens.
        let bare = """
            {"data": {"repository": {"pullRequest": {
              "locked": false, "maintainerCanModify": false, "isCrossRepository": false, "viewerDidAuthor": false,
              "viewerCanSubscribe": false, "viewerSubscription": null, "milestone": null,
              "assignees": {"nodes": []}, "labels": null, "participants": {"nodes": []}, "closingIssuesReferences": null
            }}}}
            """
        let transport = StubTransport(sequences: ["/graphql": [
            .init(body: full), .init(body: bare), .init(body: #"{"data": {"repository": null}}"#),
            .init(body: #"{"data": {"repository": {"pullRequest": {"locked": "yes"}}}}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)

        let details = try await client.details(of: ref)
        #expect(details.assignees.map(\.login) == ["ann"] && details.assignees.first?.avatarUrl != nil)
        #expect(details.labels == [IssueLabel(name: "bug", color: "d73a4a")] && details.milestone == Milestone(number: 3, title: "2027.1"))
        #expect(details.participants.map(\.login) == ["octo", "Copilot"])
        #expect(details.closingIssues.map(\.number) == [12] && details.closingIssues.first?.state == "OPEN")
        #expect(details.isSubscribed && details.canSubscribe && details.isLocked && details.isFromFork && details.isOwn && details.maintainerCanModify)
        let variables = try #require(try sent(transport.requests.first)["variables"] as? [String: Any])
        #expect(variables["owner"] as? String == "octo" && variables["name"] as? String == "revue" && variables["number"] as? Int == 7)

        #expect(try await client.details(of: ref) == PullRequestDetails())
        await #expect(throws: GitHubError.http(status: 404, message: nil)) { try await client.details(of: ref) }
        // A response that does not decode is an error, not an empty side.
        await #expect(throws: DecodingError.self) { try await client.details(of: ref) }
    }

    @Test func labelNamesAreSetAndClearedWithoutTouchingTheRest() {
        let details = PullRequestDetails(labels: [IssueLabel(name: "bug", color: "d73a4a"), IssueLabel(name: "ui", color: "ffffff")])
        #expect(details.labelNames(setting: "docs", to: true) == ["bug", "ui", "docs"])
        #expect(details.labelNames(setting: "bug", to: false) == ["ui"])
        // Setting what is set and clearing what is not change nothing.
        #expect(details.labelNames(setting: "ui", to: true).sorted() == ["bug", "ui"] && details.labelNames(setting: "docs", to: false) == ["bug", "ui"])
        #expect(PullRequestDetails().labelNames(setting: "bug", to: false).isEmpty)
    }

    @Test func readsProjectsAndFailsOnItsOwnWithoutTheScope() async throws {
        let transport = StubTransport(sequences: ["/graphql": [
            .init(body: #"{"data": {"repository": {"pullRequest": {"projectItems": {"nodes": [{"project": {"title": "Roadmap"}}, {"project": null}]}}}}}"#),
            .init(body: #"{"data": {"repository": {"pullRequest": {"projectItems": {"nodes": []}}}}}"#),
            .init(body: #"{"errors": [{"type": "INSUFFICIENT_SCOPES", "message": "The 'title' field requires one of the following scopes: ['read:project']"}]}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        #expect(try await client.projects(of: ref) == ["Roadmap"])
        #expect(try await client.projects(of: ref).isEmpty)
        await #expect(throws: GitHubError.graphQL(message: "The 'title' field requires one of the following scopes: ['read:project']")) {
            try await client.projects(of: ref)
        }
    }

    @Test func listsLabelsAndMilestonesOfARepository() async throws {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/labels": .init(body: #"[{"id": 1, "name": "bug", "color": "d73a4a", "description": null}]"#),
            "/repos/octo/revue/milestones": .init(body: #"[{"number": 3, "title": "2027.1", "state": "open"}]"#)
        ])
        let client = GitHubClient(token: "t", transport: transport)
        #expect(try await client.labels(in: "octo/revue", page: 1).items == [IssueLabel(name: "bug", color: "d73a4a")])
        #expect(try await client.milestones(in: "octo/revue", page: 2).items == [Milestone(number: 3, title: "2027.1")])
        #expect(transport.requests.last?.url?.query()?.contains("page=2") == true)
    }

    @Test func changesGoToTheIssueAndThePullRequest() async throws {
        let ok = StubTransport.Reply(body: "{}")
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/issues/7/assignees": [ok, ok],
            "/repos/octo/revue/issues/7/labels": [.init(body: "[]"), .init(status: 422, body: #"{"message": "Label does not exist"}"#)],
            "/repos/octo/revue/issues/7": [ok, ok],
            "/repos/octo/revue/issues/7/lock": [.init(status: 204, body: ""), .init(status: 204, body: ""), .init(status: 403, body: #"{"message": "Must have admin rights"}"#)],
            "/repos/octo/revue/pulls/7": [ok]
        ])
        let client = GitHubClient(token: "t", transport: transport)
        func last() -> URLRequest? { transport.requests.last }

        try await client.setAssigned(true, logins: ["ann"], to: ref)
        #expect(try last()?.httpMethod == "POST" && (sent(last())["assignees"] as? [String]) == ["ann"])
        try await client.setAssigned(false, logins: ["ann"], to: ref)
        #expect(try last()?.httpMethod == "DELETE" && (sent(last())["assignees"] as? [String]) == ["ann"])

        try await client.setLabels(["bug", "ui"], of: ref)
        #expect(try last()?.httpMethod == "PUT" && (sent(last())["labels"] as? [String]) == ["bug", "ui"])
        await #expect(throws: GitHubError.http(status: 422, message: "Label does not exist")) { try await client.setLabels(["nope"], of: ref) }

        try await client.setMilestone(3, of: ref)
        #expect(try last()?.httpMethod == "PATCH" && (sent(last())["milestone"] as? Int) == 3)
        // "No milestone" is an explicit null; a missing key would change nothing.
        try await client.setMilestone(nil, of: ref)
        #expect(try sent(last())["milestone"] is NSNull)

        try await client.setLocked(true, ref)
        #expect(last()?.httpMethod == "PUT" && last()?.url?.path == "/repos/octo/revue/issues/7/lock")
        try await client.setLocked(false, ref)
        #expect(last()?.httpMethod == "DELETE")
        await #expect(throws: GitHubError.http(status: 403, message: "Must have admin rights")) { try await client.setLocked(true, ref) }

        try await client.setMaintainerCanModify(false, ref)
        #expect(last()?.httpMethod == "PATCH" && last()?.url?.path == "/repos/octo/revue/pulls/7")
        #expect(try (sent(last())["maintainer_can_modify"] as? Bool) == false)
    }

    @Test func subscribingIsAMutationOnTheNodeID() async throws {
        let transport = StubTransport(sequences: ["/graphql": [
            .init(body: #"{"data": {"change": {"subscribable": {"viewerSubscription": "UNSUBSCRIBED"}}}}"#),
            .init(body: #"{"data": {"change": {"subscribable": {"viewerSubscription": "SUBSCRIBED"}}}}"#),
            .init(body: #"{"data": {"change": null}}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        try await client.setSubscribed(false, pullRequestID: "PR_7")
        var variables = try #require(try sent(transport.requests.last)["variables"] as? [String: Any])
        #expect(variables["id"] as? String == "PR_7" && variables["state"] as? String == "UNSUBSCRIBED")
        #expect(try (sent(transport.requests.last)["query"] as? String)?.contains("updateSubscription") == true)
        try await client.setSubscribed(true, pullRequestID: "PR_7")
        variables = try #require(try sent(transport.requests.last)["variables"] as? [String: Any])
        #expect(variables["state"] as? String == "SUBSCRIBED")
        await #expect(throws: GitHubError.invalidResponse) { try await client.setSubscribed(true, pullRequestID: "PR_7") }
    }
}
