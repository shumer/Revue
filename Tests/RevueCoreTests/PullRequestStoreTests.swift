import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct PullRequestStoreTests {
    private let ref = PullRequestRef(repository: "octo/revue", number: 7)
    private let pullJSON = """
        {"number": 7, "title": "Add pager", "state": "open", "draft": false, "user": {"login": "octo"}, "body": "Text",
         "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-02T10:00:00Z", "merged_at": null,
         "html_url": "https://github.com/octo/revue/pull/7", "labels": [],
         "head": {"ref": "pager", "sha": "abc"}, "base": {"ref": "main", "sha": "def"}}
        """

    private func review(_ id: Int, _ state: String, body: String = "", at time: String? = "2026-12-01T12:00:00Z") -> String {
        let submitted = time.map { "\"\($0)\"" } ?? "null"
        return #"{"id": \#(id), "user": {"login": "b"}, "body": "\#(body)", "state": "\#(state)", "submitted_at": \#(submitted), "html_url": "https://github.com/r/\#(id)"}"#
    }

    private func commit(_ sha: String, at time: String?) -> String {
        let date = time.map { "\"\($0)\"" } ?? "null"
        return #"{"sha": "\#(sha)", "commit": {"message": "Change \#(sha)", "author": {"name": "A", "date": \#(date)}}, "author": null, "html_url": "https://github.com/c/\#(sha)"}"#
    }

    private let checkRuns = """
        {"total_count": 2, "check_runs": [
          {"id": 1, "name": "build", "status": "completed", "conclusion": "success", "html_url": "https://github.com/octo/revue/runs/1", "app": {"name": "GitHub Actions"}},
          {"id": 2, "name": "lint", "status": "in_progress", "conclusion": null, "html_url": null, "app": null}]}
        """

    @Test func timelineMergesByDateAndDropsWhatIsNotConversation() async {
        let comments = #"[{"id": 1, "user": {"login": "a"}, "body": "Later", "created_at": "2026-12-01T13:00:00Z", "html_url": "https://github.com/c/1"}]"#
        let reviews = "[\(review(2, "APPROVED")), \(review(3, "COMMENTED")), \(review(4, "COMMENTED", body: "Summary", at: "2026-12-01T11:00:00Z")), \(review(5, "PENDING", at: nil)), \(review(6, "CHANGES_REQUESTED", at: "2026-12-01T14:00:00Z"))]"
        let commits = "[\(commit("a1", at: "2026-12-01T09:00:00Z")), \(commit("a2", at: "2026-12-01T09:30:00Z")), \(commit("a3", at: "2026-12-01T13:30:00Z")), \(commit("a0", at: nil))]"
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7": .init(body: pullJSON),
            "/repos/octo/revue/issues/7/comments": .init(body: comments),
            "/repos/octo/revue/pulls/7/reviews": .init(body: reviews),
            "/repos/octo/revue/pulls/7/commits": .init(body: commits),
            "/repos/octo/revue/issues/7/events": .init(body: "[]"),
            "/repos/octo/revue/commits/abc/check-runs": .init(body: checkRuns),
            "/repos/octo/revue/commits/abc/status": .init(body: #"{"state": "failure", "statuses": [{"id": 9, "context": "ci/legacy", "state": "error", "description": "Broken", "target_url": "https://ci.example.com/9"}]}"#)
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()

        #expect(store.pullRequest.value?.title == "Add pager")
        // Commits with nothing between them are one block, and a commit without a date goes first.
        #expect(store.timeline.value?.map(\.id) == ["commits-a0", "review-4", "review-2", "comment-1", "commits-a3", "review-6"])
        guard case .commits(let first) = store.timeline.value?.first else {
            Issue.record("Expected the first item to be a block of commits")
            return
        }
        #expect(first.map(\.sha) == ["a0", "a1", "a2"])
        #expect(store.commits.value?.count == 4)

        // A review without a summary comes into the conversation once it is known to have started a thread,
        // and leaves again; nothing is asked from GitHub for that.
        let asked = transport.requests.count
        store.reviewsWithThreads = [3, 99]
        #expect(store.timeline.value?.map(\.id) == ["commits-a0", "review-4", "review-2", "review-3", "comment-1", "commits-a3", "review-6"])
        guard case .entry(let bare)? = store.timeline.value?[3] else {
            Issue.record("Expected the review without a summary")
            return
        }
        #expect(bare.reviewID == 3 && bare.body.isEmpty && bare.kind == .reviewed)
        store.reviewsWithThreads = []
        #expect(store.timeline.value?.count == 6 && transport.requests.count == asked)

        #expect(store.checks.value?.map(\.name) == ["build", "lint", "ci/legacy"])
        #expect(store.checks.value?.map(\.state) == [.success, .pending, .failure])
        #expect(store.checks.value?.last?.detail == "Broken" && store.checks.value?.first?.detail == "GitHub Actions")
        // Loading the commits tab after that asks GitHub for nothing.
        await store.loadCommits()
        #expect(transport.requests.filter { $0.url?.path.hasSuffix("/pulls/7/commits") == true }.count == 1)
    }

    @Test func checksFailOnTheirOwnAndAreSummedUpInOneLine() async {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7": .init(body: pullJSON),
            "/repos/octo/revue/issues/7/comments": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/reviews": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/commits": .init(body: "[]"),
            "/repos/octo/revue/issues/7/events": .init(body: "[]"),
            "/repos/octo/revue/commits/abc/check-runs": .init(status: 403, body: #"{"message": "Resource not accessible by personal access token"}"#),
            "/repos/octo/revue/commits/abc/status": .init(body: #"{"state": "pending", "statuses": []}"#)
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.checks.error as? GitHubError == .http(status: 403, message: "Resource not accessible by personal access token"))
        #expect(store.timeline.value?.isEmpty == true && store.pullRequest.value != nil)

        func check(_ state: CheckState) -> Check { Check(id: UUID().uuidString, name: "c", state: state) }
        #expect(CheckSummary([]) == nil)
        #expect(CheckSummary([check(.success)])?.text == "The check passed")
        #expect(CheckSummary([check(.success), check(.skipped), check(.neutral)])?.state == .success)
        #expect(CheckSummary([check(.success), check(.pending), check(.failure)])?.text == "1 of 3 checks failed")
        #expect(CheckSummary([check(.success), check(.pending), check(.cancelled)])?.text == "1 of 3 checks still running")
        #expect(CheckSummary([check(.success), check(.cancelled)])?.state == .cancelled)
        // The head of the block: a verdict, and how many ended how, without the kinds that have none.
        let mixed = CheckSummary([check(.failure), check(.pending), check(.pending), check(.cancelled), check(.success), check(.skipped), check(.neutral)])
        #expect(mixed?.title == "Some checks failed" && mixed?.counts == "1 failed, 2 running, 1 cancelled, 1 passed, 2 skipped")
        #expect(CheckSummary([check(.failure)])?.title == "All checks failed" && CheckSummary([check(.failure)])?.counts == "1 failed")
        #expect(CheckSummary([check(.success), check(.pending)])?.title == "Checks are still running")
        #expect(CheckSummary([check(.success), check(.cancelled)])?.title == "Some checks were cancelled")
        #expect(CheckSummary([check(.success), check(.skipped)])?.title == "All checks passed")
        #expect(CheckSummary([check(.skipped)])?.counts == "1 skipped")
    }

    private func event(_ id: Int, _ kind: String, at time: String, _ extra: String = "") -> String {
        #"{"id": \#(id), "event": "\#(kind)", "actor": {"login": "a"}, "created_at": "\#(time)"\#(extra)}"#
    }

    @Test func eventsAreWordedPlacedByTimeAndUnknownOnesLeftOut() async {
        let events = "[" + [
            event(1, "review_requested", at: "2026-12-01T10:00:00Z", #", "requested_reviewer": {"login": "b"}"#),
            event(2, "review_requested", at: "2026-12-01T10:00:01Z", #", "requested_team": {"name": "core"}"#),
            event(3, "review_request_removed", at: "2026-12-01T10:00:02Z", #", "requested_reviewer": {"login": "b"}"#),
            event(4, "labeled", at: "2026-12-01T10:00:03Z", #", "label": {"name": "bug", "color": "ff0000"}"#),
            event(5, "unlabeled", at: "2026-12-01T10:00:04Z", #", "label": {"name": "bug", "color": "ff0000"}"#),
            event(6, "renamed", at: "2026-12-01T10:00:05Z", #", "rename": {"from": "Old", "to": "New"}"#),
            event(7, "head_ref_force_pushed", at: "2026-12-01T10:00:06Z"),
            event(8, "assigned", at: "2026-12-01T10:00:07Z", #", "assignee": {"login": "c"}"#),
            event(9, "closed", at: "2026-12-01T10:00:08Z"),
            event(10, "reopened", at: "2026-12-01T10:00:09Z"),
            event(11, "subscribed", at: "2026-12-01T10:00:10Z"),
            // A label event that lost its label has nothing to say.
            event(12, "labeled", at: "2026-12-01T10:00:11Z"),
            event(13, "merged", at: "2026-12-01T15:00:00Z"),
            event(14, "closed", at: "2026-12-01T15:00:01Z"),
            event(15, "head_ref_deleted", at: "2026-12-01T15:00:30Z")
        ].joined(separator: ",") + "]"
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7": .init(body: pullJSON),
            "/repos/octo/revue/issues/7/comments": .init(body: #"[{"id": 1, "user": {"login": "a"}, "body": "Hi", "created_at": "2026-12-01T13:00:00Z", "html_url": "https://github.com/c/1"}]"#),
            "/repos/octo/revue/pulls/7/reviews": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/commits": .init(body: "[\(commit("a1", at: "2026-12-01T09:00:00Z"))]"),
            "/repos/octo/revue/issues/7/events": .init(body: events)
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.loadTimeline()

        let items = store.timeline.value ?? []
        #expect(items.map(\.id) == ["commits-a1", "event-1", "event-3", "event-4", "event-5", "event-6", "event-7", "event-8",
                                    "event-9", "event-10", "comment-1", "event-13", "event-15"])
        let texts = items.compactMap { item -> String? in
            if case .event(let event) = item { event.text } else { nil }
        }
        #expect(texts == ["requested a review from b and the team core", "removed the review request for b",
                          "added the label bug", "removed the label bug", "changed the title from \"Old\" to \"New\"", "force-pushed the branch",
                          "assigned c", "closed this pull request", "reopened this pull request", "merged this pull request", "deleted the branch"])
        #expect(!store.timelineIsCut)
        #expect(Timeline.events([]).isEmpty)
    }

    @Test func eventsOfOneKindByOnePersonAtOnceReadAsOne() throws {
        let json = "[" + [
            event(1, "review_requested", at: "2026-12-01T10:00:00Z", #", "requested_reviewer": {"login": "b"}"#),
            event(2, "review_requested", at: "2026-12-01T10:00:01Z", #", "requested_reviewer": {"login": "c"}"#),
            event(3, "review_requested", at: "2026-12-01T10:00:02Z", #", "requested_reviewer": {"login": "d"}"#),
            // Later than a minute after the last one: a request of its own.
            event(4, "review_requested", at: "2026-12-01T10:05:00Z", #", "requested_reviewer": {"login": "e"}"#),
            event(5, "labeled", at: "2026-12-01T10:05:01Z", #", "label": {"name": "bug", "color": "ff0000"}"#),
            event(6, "labeled", at: "2026-12-01T10:05:02Z", #", "label": {"name": "ui", "color": "00ff00"}"#),
            // Force pushes are never joined, however close.
            event(7, "head_ref_force_pushed", at: "2026-12-01T10:05:03Z"),
            event(8, "head_ref_force_pushed", at: "2026-12-01T10:05:04Z")
        ].joined(separator: ",") + "]"
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        var events = try decoder.decode([IssueEvent].self, from: Data(json.utf8))
        #expect(Timeline.events(events).map(\.text) == ["requested a review from b, c and d", "requested a review from e",
                                                        "added the labels bug and ui", "force-pushed the branch", "force-pushed the branch"])
        #expect(Timeline.events(events).map(\.id) == ["event-1", "event-4", "event-5", "event-7", "event-8"])
        // Another person in between breaks the run.
        events = try decoder.decode([IssueEvent].self, from: Data(json.replacingOccurrences(of: #""id": 2, "event": "review_requested", "actor": {"login": "a"}"#,
                                                                                         with: #""id": 2, "event": "review_requested", "actor": {"login": "z"}"#).utf8))
        #expect(Timeline.events(events).prefix(3).map(\.text) == ["requested a review from b", "requested a review from c", "requested a review from d"])
    }

    @Test func theLastVerdictOfEachReviewerStands() {
        func entry(_ id: Int, _ kind: TimelineEntry.Kind, by login: String?) -> TimelineItem {
            .entry(TimelineEntry(id: "review-\(id)", kind: kind, author: login.map { Owner(login: $0) }, body: "",
                                 date: Date(timeIntervalSince1970: Double(id)), htmlUrl: URL(filePath: "/")))
        }
        let items = [
            entry(1, .approved, by: "ann"),
            entry(2, .changesRequested, by: "bob"),
            entry(3, .comment, by: "bob"),
            entry(4, .reviewed, by: "ann"),
            entry(5, .changesRequested, by: "ann"),
            entry(6, .approved, by: "cy"),
            entry(7, .dismissed, by: "cy"),
            entry(8, .approved, by: nil),
            entry(9, .approved, by: "bob")
        ]
        // Comments change nothing, a dismissal takes the verdict away, and the order is that of the last word.
        #expect(Timeline.verdicts(in: items) == [ReviewVerdict(reviewer: Owner(login: "ann"), approved: false),
                                                ReviewVerdict(reviewer: Owner(login: "bob"), approved: true)])
        #expect(Timeline.verdicts(in: []).isEmpty)
    }

    @Test func aConversationLongerThanTheLimitSaysSo() async {
        let next = #"<https://api.github.com/repos/octo/revue/issues/7/events?per_page=100&page=2>; rel="next""#
        let transport = StubTransport(replies: [
            "/repos/octo/revue/issues/7/comments": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/reviews": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/commits": .init(body: "[]"),
            "/repos/octo/revue/issues/7/events": .init(headers: ["Link": next], body: "[\(event(1, "reopened", at: "2026-12-01T10:00:00Z"))]")
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.loadTimeline()
        #expect(store.timelineIsCut && store.timeline.value?.count == 5)
    }

    @Test func runningChecksAreFetchedAgainUntilTheyFinishAndThenThePullRequestIs() async {
        func runs(_ status: String, _ conclusion: String) -> StubTransport.Reply {
            .init(body: #"{"total_count": 1, "check_runs": [{"id": 1, "name": "build", "status": "\#(status)", "conclusion": \#(conclusion), "html_url": null, "app": null}]}"#)
        }
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/pulls/7": [.init(body: pullJSON)],
            "/repos/octo/revue/issues/7/comments": [.init(body: "[]")],
            "/repos/octo/revue/pulls/7/reviews": [.init(body: "[]")],
            "/repos/octo/revue/pulls/7/commits": [.init(body: "[]")],
            "/repos/octo/revue/issues/7/events": [.init(body: "[]")],
            "/repos/octo/revue/commits/abc/check-runs": [runs("in_progress", "null"), runs("in_progress", "null"), runs("completed", "\"success\"")],
            "/repos/octo/revue/commits/abc/status": [.init(body: #"{"state": "pending", "statuses": []}"#)]
        ])
        func count(_ suffix: String) -> Int { transport.requests.filter { $0.url?.path.hasSuffix(suffix) == true }.count }
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.hasRunningChecks && count("/check-runs") == 1)

        await store.refreshRunningChecks()
        #expect(store.hasRunningChecks && count("/check-runs") == 2 && count("/pulls/7") == 1)
        // The last check finished: the pull request is asked for again, because it may be mergeable now.
        await store.refreshRunningChecks()
        #expect(!store.hasRunningChecks && count("/pulls/7") == 2)
        // Nothing is running, so nothing is asked.
        let before = transport.requests.count
        await store.refreshRunningChecks()
        #expect(transport.requests.count == before)
    }

    @Test func pollingCallsUntilItIsCancelled() async {
        @MainActor final class Counter { var calls = 0 }
        let counter = Counter()
        let task = Task { @MainActor in
            await Polling.every(.milliseconds(5)) { counter.calls += 1 }
        }
        // Other suites share the main actor, so this waits for the calls instead of for a fixed time.
        for _ in 0..<400 where counter.calls < 2 { try? await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        await task.value
        let calls = counter.calls
        #expect(calls >= 2)
        // Cancelled means stopped: nothing is called after that.
        try? await Task.sleep(for: .milliseconds(30))
        #expect(counter.calls == calls)
    }

    @Test func failedPullRequestStopsBeforeTheTimeline() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7": .init(status: 404, body: #"{"message": "Not Found"}"#)])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()

        #expect(store.pullRequest.error as? GitHubError == .http(status: 404, message: "Not Found"))
        #expect(store.timeline.value == nil && transport.requests.count == 1)
    }

    @Test func timelineFailureKeepsThePullRequestAndCommitsLoadOnce() async {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/pulls/7": .init(body: pullJSON),
            "/repos/octo/revue/issues/7/comments": .init(status: 500, body: #"{"message": "Server Error"}"#),
            "/repos/octo/revue/pulls/7/reviews": .init(body: "[]"),
            "/repos/octo/revue/pulls/7/commits": .init(body: "[]")
        ])
        let store = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.pullRequest.value != nil)
        #expect(store.timeline.error != nil)

        await store.loadCommits()
        await store.loadCommits()
        #expect(store.commits.value?.isEmpty == true)
        // Once with the failed timeline, once for the tab, and not again after that.
        #expect(transport.requests.filter { $0.url?.path.hasSuffix("/commits") == true }.count == 2)
    }

    @Test func queuesSearchAndRepositoryListsUseTheirEndpoints() async {
        let transport = StubTransport(replies: [
            "/search/issues": .init(body: #"{"total_count": 0, "items": []}"#),
            "/repos/octo/revue/pulls": .init(body: "[]")
        ])
        let client = GitHubClient(token: "t", transport: transport)
        let queue = PagedStore(query: PullRequestQuery.reviewRequested, client: client)
        await queue.reload()
        #expect(transport.requests.last?.url?.query(percentEncoded: false)?.contains("review-requested:@me") == true)
        #expect(queue.items.isEmpty && queue.state.value != nil)

        await queue.load(.authored)
        #expect(transport.requests.last?.url?.query(percentEncoded: false)?.contains("author:@me") == true)

        let list = PagedStore(query: PullRequestQuery.repository("octo/revue", .open), client: client)
        await list.load(.repository("octo/revue", .closed))
        #expect(transport.requests.last?.url?.path == "/repos/octo/revue/pulls")
        #expect(transport.requests.last?.url?.query()?.contains("state=closed") == true)
    }

    @Test func listRowsCarryChecksAndReviewAndSurviveWithoutThem() async {
        let pull = """
        [{"number": 7, "node_id": "PR_7", "title": "Add pager", "state": "open", "draft": false, "user": {"login": "octo"}, "body": null,
          "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-02T10:00:00Z", "merged_at": null,
          "html_url": "https://github.com/octo/revue/pull/7", "labels": [],
          "head": {"ref": "pager", "sha": "abc", "label": "octo:pager"}, "base": {"ref": "main", "sha": "def", "label": "octo:main"}}]
        """
        let signals = """
        {"data": {"nodes": [{"id": "PR_7", "reviewDecision": "APPROVED",
          "commits": {"nodes": [{"commit": {"statusCheckRollup": {"state": "FAILURE"}}}]}, "latestOpinionatedReviews": {"nodes": []}}]}}
        """
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/pulls": [.init(body: pull)],
            "/graphql": [.init(body: signals), .init(status: 502, body: "{}")]
        ])
        let list = PagedStore(query: PullRequestQuery.repository("octo/revue", .open), client: GitHubClient(token: "t", transport: transport))

        await list.reload()
        #expect(list.items.first?.signals == PullRequestSignals(checks: .failure, review: .approved))

        // The second request for the marks fails: the list still shows, without them.
        await list.reload()
        #expect(list.items.count == 1 && list.state.value != nil)
        #expect(list.items.first?.signals == nil)
    }

    @Test func mergeStandingReadsWhatGitHubReports() {
        #expect(MergeStanding(mergeable: nil, state: "unknown") == .checking)
        #expect(MergeStanding(mergeable: false, state: "dirty") == .conflicts)
        #expect(MergeStanding(mergeable: false, state: "clean") == .conflicts)
        #expect(MergeStanding(mergeable: true, state: "clean") == .ready)
        #expect(MergeStanding(mergeable: true, state: "blocked") == .blocked)
        #expect(MergeStanding(mergeable: true, state: "behind") == .behind)
        #expect(MergeStanding(mergeable: true, state: "unstable") == .unstable)
        #expect(MergeStanding(mergeable: true, state: "has_hooks") == .noConflicts)
        #expect(MergeStanding(mergeable: true, state: nil) == .noConflicts)
    }

    @Test func theMergeButtonSaysWhenRulesBlockTheMerge() {
        #expect(MergeStanding.blocked.mergeButtonTitle == "Merge anyway...")
        for standing in [MergeStanding.checking, .conflicts, .ready, .behind, .unstable, .noConflicts] {
            #expect(standing.mergeButtonTitle == "Merge...")
        }
    }

    @Test func theOneWhoWritesIsNotOfferedAsAMention() async {
        let transport = StubTransport(replies: ["/repos/octo/revue/pulls/7": .init(body: pullJSON)])
        // The author is the one looking; logins are compared without their case.
        let mine = PullRequestStore(ref: ref, viewer: "Octo", client: GitHubClient(token: "t", transport: transport))
        await mine.load()
        #expect(!mine.mentionPeople.contains { $0.login == "octo" })

        // Without a known account nobody is left out.
        let anyone = PullRequestStore(ref: ref, client: GitHubClient(token: "t", transport: transport))
        await anyone.load()
        #expect(anyone.mentionPeople.first?.login == "octo")
    }

    @Test func aDescriptionLosesOnlyAHeadingThatRepeatsTheTitle() {
        let title = "IR-7 - Add pager"
        #expect(PullRequestBody.withoutRepeatedTitle("# IR-7 - Add pager\n\n## Summary\nText", title: title) == "## Summary\nText")
        #expect(PullRequestBody.withoutRepeatedTitle("\n  ## ir-7 - add PAGER ##  \n\n\nText", title: " \(title) ") == "Text")
        #expect(PullRequestBody.withoutRepeatedTitle("# IR-7 - Add pager", title: title) == "")
        // Another heading, the title as plain text, and a title further down all stay.
        #expect(PullRequestBody.withoutRepeatedTitle("# Summary\nText", title: title) == "# Summary\nText")
        #expect(PullRequestBody.withoutRepeatedTitle("IR-7 - Add pager\nText", title: title) == "IR-7 - Add pager\nText")
        #expect(PullRequestBody.withoutRepeatedTitle("Intro\n# IR-7 - Add pager", title: title) == "Intro\n# IR-7 - Add pager")
        #expect(PullRequestBody.withoutRepeatedTitle("", title: title) == "" && PullRequestBody.withoutRepeatedTitle(" \n ", title: title) == " \n ")
    }

    @Test func copilotIsOfferedAskedAndGivenUpOnWhereTheRepositoryHasNone() async {
        func stand(_ requested: Bool, efforts: String = #"["LITE", "MAX"]"#) -> StubTransport.Reply {
            let reviewer = requested ? #"{"requestedReviewer": {"login": "copilot-pull-request-reviewer"}}"# : ""
            return .init(body: #"{"data": {"repository": {"repositoryCopilotCodeReviewSettings": {"availableReviewEfforts": \#(efforts), "reviewEffort": {"effective": "LITE"}}, "pullRequest": {"reviewRequests": {"nodes": [\#(reviewer)]}}}}}"#)
        }
        func store(_ repository: String, pull: String, graphQL: [StubTransport.Reply]) -> (PullRequestStore, StubTransport) {
            let reviews = #"[{"id": 2, "user": {"login": "copilot-pull-request-reviewer[bot]"}, "body": "First", "state": "COMMENTED", "submitted_at": "2026-12-01T11:00:00Z", "html_url": "https://github.com/r/2"}, {"id": 3, "user": {"login": "copilot-pull-request-reviewer[bot]"}, "body": "Second", "state": "COMMENTED", "submitted_at": "2026-12-01T12:00:00Z", "html_url": "https://github.com/r/3"}, {"id": 4, "user": {"login": "ann"}, "body": "Mine", "state": "COMMENTED", "submitted_at": "2026-12-01T13:00:00Z", "html_url": "https://github.com/r/4"}]"#
            let transport = StubTransport(sequences: [
                "/repos/\(repository)/pulls/7": [.init(body: pull)],
                // The conversation is read with the load, with the request and when the review came.
                "/repos/\(repository)/issues/7/comments": Array(repeating: .init(body: "[]"), count: 3),
                "/repos/\(repository)/pulls/7/reviews": Array(repeating: .init(body: reviews), count: 3),
                "/repos/\(repository)/pulls/7/commits": Array(repeating: .init(body: "[]"), count: 3),
                "/repos/\(repository)/issues/7/events": Array(repeating: .init(body: "[]"), count: 3),
                "/graphql": graphQL
            ])
            return (PullRequestStore(ref: PullRequestRef(repository: repository, number: 7), client: GitHubClient(token: "t", transport: transport)), transport)
        }
        let withID = pullJSON.replacingOccurrences(of: #""number": 7,"#, with: #""number": 7, "node_id": "PR_7","#)

        // Offered, asked, and then seen as asked.
        let (asked, transport) = store("octo/asked", pull: withID, graphQL: [
            stand(false), .init(body: #"{"data": {"request": {"success": true, "failureReason": null}}}"#), stand(true), stand(true), stand(false)
        ])
        #expect(!asked.offersCopilot && asked.lastCopilotReview == nil)
        await asked.load()
        #expect(asked.offersCopilot && asked.copilot.value?.isRequested == false && asked.copilot.value?.defaultEffort == .lite)
        #expect(asked.lastCopilotReview == "review-3")
        await asked.requestCopilotReview(effort: .max)
        #expect(asked.sender.error == nil && asked.copilot.value?.isRequested == true)
        let sent = transport.requests.compactMap { $0.httpBody.flatMap { String(data: $0, encoding: .utf8) } }
        #expect(sent.contains { $0.contains("requestCopilotCodeReview") && $0.contains("PR_7") && $0.contains("MAX") })
        // The conversation was read again with the request, for the line GitHub adds to it.
        func conversationReads() -> Int { transport.requests.count { $0.url?.path == "/repos/octo/asked/issues/7/events" } }
        #expect(conversationReads() == 2)
        // Still awaited: only where Copilot stands is asked. Then the review came: the conversation is read again.
        #expect(await asked.refreshAwaitedCopilot() == false && conversationReads() == 2)
        #expect(await asked.refreshAwaitedCopilot() == true && conversationReads() == 3 && asked.copilot.value?.isRequested == false)
        // Nobody is awaited any more, so nothing is asked.
        let quiet = transport.requests.count
        #expect(await asked.refreshAwaitedCopilot() == false && transport.requests.count == quiet)

        // Out of quota: the refusal is shown, and Copilot stays on offer.
        let (refused, _) = store("octo/refused", pull: withID, graphQL: [
            stand(false), .init(body: #"{"data": {"request": {"success": false, "failureReason": "NO_QUOTA_REMAINING"}}}"#), stand(false)
        ])
        await refused.load()
        await refused.requestCopilotReview(effort: .lite)
        #expect(refused.sender.error as? CopilotReviewRefusal == CopilotReviewRefusal(reason: "NO_QUOTA_REMAINING") && refused.offersCopilot)

        // The repository gets no Copilot reviews: not offered again, in another pull request of it either.
        let (without, _) = store("octo/without", pull: withID, graphQL: [
            stand(false), .init(body: #"{"data": {"request": {"success": false, "failureReason": "REPOSITORY_INELIGIBLE"}}}"#), stand(false)
        ])
        await without.load()
        #expect(without.offersCopilot)
        await without.requestCopilotReview(effort: .lite)
        #expect(without.sender.error != nil && !without.offersCopilot)
        let (sibling, _) = store("octo/without", pull: withID, graphQL: [stand(false)])
        await sibling.load()
        #expect(!sibling.offersCopilot)

        // No effort allowed, the read failed, or no node id to ask with: nothing is offered or sent.
        let (none, _) = store("octo/none", pull: withID, graphQL: [stand(false, efforts: "[]")])
        await none.load()
        #expect(!none.offersCopilot)
        let (broken, _) = store("octo/broken", pull: withID, graphQL: [.init(status: 500, body: "{}")])
        await broken.load()
        #expect(!broken.offersCopilot && broken.copilot.error != nil && broken.pullRequest.value != nil)
        let (bare, bareTransport) = store("octo/bare", pull: pullJSON, graphQL: [stand(false)])
        await bare.load()
        let before = bareTransport.requests.count
        await bare.requestCopilotReview(effort: .lite)
        #expect(bareTransport.requests.count == before)
    }
}
