import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct PullRequestDetailsStoreTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)
    private let noProjects = StubTransport.Reply(body: #"{"data": {"repository": {"pullRequest": {"projectItems": {"nodes": []}}}}}"#)

    private func details(labels: String = "", assignees: String = "", locked: Bool = false, subscribed: Bool = true) -> StubTransport.Reply {
        .init(body: """
            {"data": {"repository": {"pullRequest": {
              "locked": \(locked), "maintainerCanModify": true, "isCrossRepository": false, "viewerDidAuthor": true,
              "viewerCanSubscribe": true, "viewerSubscription": "\(subscribed ? "SUBSCRIBED" : "UNSUBSCRIBED")", "milestone": null,
              "assignees": {"nodes": [\(assignees)]}, "labels": {"nodes": [\(labels)]}, "participants": {"nodes": []},
              "closingIssuesReferences": {"nodes": []}
            }}}}
            """)
    }

    private func store(_ sequences: [String: [StubTransport.Reply]]) -> (PullRequestStore, StubTransport) {
        let transport = StubTransport(sequences: sequences)
        return (PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport)), transport)
    }

    private func sent(_ request: URLRequest?) -> [String: Any] {
        // A request without a body, or one that is not JSON, reads as empty here; the test then fails on the value.
        (request?.httpBody).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    @Test func detailsAndProjectsLoadAndFailApart() async {
        let (store, _) = store(["/graphql": [
            details(labels: #"{"name": "bug", "color": "d73a4a"}"#),
            .init(body: #"{"errors": [{"message": "requires one of the following scopes: ['read:project']"}]}"#),
            .init(status: 500, body: "{}"),
            .init(body: #"{"data": {"repository": {"pullRequest": {"projectItems": {"nodes": [{"project": {"title": "Roadmap"}}]}}}}}"#)
        ]])
        await store.loadDetails()
        #expect(store.details.value?.labels.map(\.name) == ["bug"] && store.details.value?.isSubscribed == true)
        #expect(store.projects.error as? GitHubError == .graphQL(message: "requires one of the following scopes: ['read:project']"))

        await store.loadDetails()
        #expect(store.details.error != nil && store.projects.value == ["Roadmap"])
    }

    @Test func aLabelIsToggledAmongTheOnesThatAreSet() async {
        let bug = #"{"name": "bug", "color": "d73a4a"}"#
        let (store, transport) = store([
            "/graphql": [details(labels: bug), noProjects, details(labels: "\(bug), {\"name\": \"ui\", \"color\": \"ffffff\"}"), noProjects, details(), noProjects],
            "/repos/octo/revue/issues/7/labels": [.init(body: "[]"), .init(body: "[]"), .init(status: 422, body: #"{"message": "No such label"}"#)]
        ])
        // Before the details are known nothing is sent: a list of labels would replace the ones that are set.
        await store.setLabel("ui", to: true)
        #expect(transport.requests.isEmpty)

        await store.loadDetails()
        await store.setLabel("ui", to: true)
        #expect(sent(transport.requests.last { $0.httpMethod == "PUT" })["labels"] as? [String] == ["bug", "ui"])
        #expect(store.details.value?.labels.map(\.name) == ["bug", "ui"])

        await store.setLabel("bug", to: false)
        #expect(sent(transport.requests.last { $0.httpMethod == "PUT" })["labels"] as? [String] == ["ui"])
        #expect(store.details.value?.labels.isEmpty == true)

        // A refusal is kept for the screen, and the details are not read again.
        let before = transport.requests.count
        await store.setLabel("nope", to: true)
        #expect(store.sender.error as? GitHubError == .http(status: 422, message: "No such label") && transport.requests.count == before + 1)
    }

    @Test func everyChangeGoesOutAndTheDetailsAreReadBack() async {
        let pull = """
            {"number": 7, "node_id": "PR_7", "title": "Add pager", "state": "open", "draft": false, "user": {"login": "octo"}, "body": null,
             "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-02T10:00:00Z", "merged_at": null,
             "html_url": "https://github.com/octo/revue/pull/7", "labels": [], "requested_reviewers": [],
             "head": {"ref": "pager", "sha": "abc"}, "base": {"ref": "main", "sha": "def"}}
            """
        let ok = StubTransport.Reply(body: "{}")
        let changed = #"{"data": {"change": {"subscribable": {"viewerSubscription": "UNSUBSCRIBED"}}}}"#
        let (store, transport) = store([
            "/repos/octo/revue/pulls/7": [.init(body: pull), ok],
            "/repos/octo/revue/issues/7/assignees": [ok, ok],
            "/repos/octo/revue/issues/7": [ok, ok],
            "/repos/octo/revue/issues/7/lock": [.init(status: 204, body: ""), .init(status: 204, body: "")],
            // The load asks where Copilot stands; then every change is followed by the details and the projects.
            "/graphql": [.init(status: 500, body: "{}")]
                + Array(repeating: [details(), noProjects], count: 6).flatMap { $0 }
                + [.init(body: changed), details(subscribed: false), noProjects, details(), noProjects]
        ])
        // No node id yet: a subscription has nothing to name.
        await store.setSubscribed(false)
        #expect(transport.requests.isEmpty)
        await store.load()
        func last(_ method: String) -> URLRequest? { transport.requests.last { $0.httpMethod == method && $0.url?.path != "/graphql" } }

        await store.setAssigned(true, login: " ann ")
        #expect(sent(last("POST"))["assignees"] as? [String] == ["ann"] && store.details.value != nil)
        await store.setAssigned(false, login: "ann")
        #expect(sent(last("DELETE"))["assignees"] as? [String] == ["ann"])
        let quiet = transport.requests.count
        await store.setAssigned(true, login: "  ")
        #expect(transport.requests.count == quiet)

        await store.setMilestone(Milestone(number: 3, title: "2027.1"))
        #expect(sent(last("PATCH"))["milestone"] as? Int == 3)
        await store.setMilestone(nil)
        #expect(sent(last("PATCH"))["milestone"] is NSNull)

        await store.setLocked(true)
        #expect(last("PUT")?.url?.path == "/repos/octo/revue/issues/7/lock")
        await store.setLocked(false)
        #expect(last("DELETE")?.url?.path == "/repos/octo/revue/issues/7/lock")

        await store.setSubscribed(false)
        #expect(store.details.value?.isSubscribed == false && store.sender.error == nil)

        await store.setMaintainerCanModify(false)
        #expect(sent(last("PATCH"))["maintainer_can_modify"] as? Bool == false && last("PATCH")?.url?.path == "/repos/octo/revue/pulls/7")
    }

    @Test func labelsAndMilestonesOfTheRepositoryAreAskedOnce() async {
        let (store, transport) = store([
            "/repos/octo/revue/labels": [.init(body: #"[{"name": "bug", "color": "d73a4a"}]"#)],
            "/repos/octo/revue/milestones": [.init(status: 404, body: #"{"message": "Not Found"}"#)]
        ])
        await store.loadRepositoryLabels()
        await store.loadRepositoryLabels()
        #expect(store.repositoryLabels.value?.map(\.name) == ["bug"])
        await store.loadMilestones()
        #expect(store.milestones.error != nil && transport.requests.count == 2)
    }
}
