import Foundation
import TestSupport
import Testing
@testable import GitHubAPI

struct ChecksTests {
    private func run(_ id: Int, _ status: String, _ conclusion: String?) -> String {
        let value = conclusion.map { "\"\($0)\"" } ?? "null"
        let ended = conclusion == nil ? "null" : "\"2026-12-10T10:01:12Z\""
        return #"{"id": \#(id), "name": "job \#(id)", "status": "\#(status)", "conclusion": \#(value), "html_url": "https://github.com/octo/revue/runs/\#(id)", "app": {"name": "GitHub Actions", "slug": "github-actions"}, "started_at": "2026-12-10T10:00:00Z", "completed_at": \#(ended)}"#
    }

    @Test func checkRunsAndStatusesBecomeOneList() async throws {
        let runs = [run(1, "completed", "success"), run(2, "completed", "failure"), run(3, "completed", "timed_out"), run(4, "queued", nil),
                    run(5, "completed", "cancelled"), run(6, "completed", "skipped"), run(7, "completed", "neutral"), run(8, "completed", "something_new")]
        let statuses = """
        {"state": "pending", "statuses": [
          {"id": 20, "context": "ci/old", "state": "success", "description": null, "target_url": null},
          {"id": 21, "context": "ci/slow", "state": "pending", "description": "Waiting", "target_url": "https://ci.example.com/21"}]}
        """
        let transport = StubTransport(replies: [
            "/repos/octo/revue/commits/abc/check-runs": .init(body: #"{"total_count": 8, "check_runs": [\#(runs.joined(separator: ","))]}"#),
            "/repos/octo/revue/commits/abc/status": .init(body: statuses)
        ])
        let checks = try await GitHubClient(token: "t", transport: transport).checks(of: "octo/revue", sha: "abc")

        #expect(checks.map(\.state) == [.success, .failure, .failure, .pending, .cancelled, .skipped, .neutral, .neutral, .success, .pending])
        #expect(checks.first == Check(id: "run-1", name: "job 1", state: .success, detail: "GitHub Actions",
                                      url: URL(string: "https://github.com/octo/revue/runs/1"), run: .init(id: 1, isActionsJob: true),
                                      startedAt: Date(timeIntervalSince1970: 1_796_896_800), completedAt: Date(timeIntervalSince1970: 1_796_896_872)))
        // A check that is still queued has no end, and a commit status has no times and nothing to open inside the app.
        #expect(checks[3].startedAt != nil && checks[3].completedAt == nil)
        #expect(checks.last?.run == nil && checks.last?.startedAt == nil)
        #expect(checks.last == Check(id: "status-21", name: "ci/slow", state: .pending, detail: "Waiting", url: URL(string: "https://ci.example.com/21")))
        #expect(Set(checks.map(\.id)).count == checks.count)
        #expect(transport.requests.allSatisfy { $0.url?.query()?.contains("per_page=100") == true })
    }

    @Test func aRunThatWasRunAgainIsLeftOutAndParallelNamesakesStay() {
        func check(_ id: Int, _ name: String, _ state: CheckState, from start: Double?, to end: Double?, app: String = "GitHub Actions") -> Check {
            Check(id: "run-\(id)", name: name, state: state, detail: app, startedAt: start.map(Date.init(timeIntervalSince1970:)),
                  completedAt: end.map(Date.init(timeIntervalSince1970:)))
        }
        let checks = [
            check(1, "build", .success, from: 500, to: 600), check(2, "git-config", .success, from: 500, to: 504),
            // The first attempt, a day earlier.
            check(3, "build", .failure, from: 100, to: 105), check(4, "git-config", .success, from: 100, to: 103),
            // Same name in another workflow, running at the same time: both count.
            check(5, "lint", .failure, from: 500, to: 520), check(6, "lint", .success, from: 505, to: 530),
            // Same name from another app, and a run still going with an older one behind it.
            check(7, "build", .failure, from: 100, to: 105, app: "Other CI"),
            check(8, "deploy", .success, from: 100, to: 110), check(9, "deploy", .pending, from: 700, to: nil),
            check(10, "queued", .pending, from: nil, to: nil)
        ]
        #expect(Check.current(checks).map(\.id) == ["run-1", "run-2", "run-5", "run-6", "run-7", "run-9", "run-10"])
        #expect(Check.current([]).isEmpty)
    }

    @Test func readsOneCheckRunItsAnnotationsStepsAndLog() async throws {
        let ref = CheckRef(repository: "octo/revue", id: 5, isActionsJob: true)
        let transport = StubTransport(replies: [
            "/repos/octo/revue/check-runs/5": .init(body: """
                {"id": 5, "name": "build", "status": "completed", "conclusion": "failure", "started_at": "2026-12-10T10:00:00Z",
                 "completed_at": "2026-12-10T10:01:12Z", "html_url": "https://github.com/octo/revue/runs/5",
                 "output": {"title": "Build failed", "summary": "One **error**", "text": null}, "app": {"name": "GitHub Actions", "slug": "github-actions"}}
                """),
            "/repos/octo/revue/check-runs/5/annotations": .init(body: #"[{"path": "Sources/A.swift", "start_line": 12, "annotation_level": "failure", "title": null, "message": "Cannot find x"}]"#),
            "/repos/octo/revue/actions/jobs/5": .init(body: """
                {"id": 5, "workflow_name": "Release", "steps": [
                  {"number": 1, "name": "Set up job", "status": "completed", "conclusion": "success", "started_at": "2026-12-10T10:00:00Z", "completed_at": "2026-12-10T10:00:03Z"},
                  {"number": 2, "name": "Build", "status": "in_progress", "conclusion": null, "started_at": "2026-12-10T10:00:03Z", "completed_at": null}]}
                """),
            "/repos/octo/revue/actions/jobs/5/logs": .init(body: "2026-12-10T10:00:00.0000000Z Hello\n")
        ])
        let client = GitHubClient(token: "t", transport: transport)

        let run = try await client.checkRun(ref)
        #expect(run.state == .failure && run.isActionsJob && run.output?.summary == "One **error**" && run.completedAt != nil)
        let annotations = try await client.annotations(of: ref)
        #expect(annotations.first?.path == "Sources/A.swift" && annotations.first?.startLine == 12 && annotations.first?.message == "Cannot find x")
        let job = try await client.actionsJob(ref)
        #expect(job.steps?.map(\.state) == [.success, .pending] && job.steps?.map(\.id) == [1, 2] && job.workflowName == "Release")
        #expect(try await client.actionsJobLog(ref) == "2026-12-10T10:00:00.0000000Z Hello\n")

        // A job that has not started reports no steps, and another app is not an Actions job.
        let waiting = StubTransport(replies: [
            "/repos/octo/revue/actions/jobs/5": .init(body: #"{"id": 5, "workflow_name": null}"#),
            "/repos/octo/revue/check-runs/5": .init(body: #"{"id": 5, "name": "lint", "status": "queued", "conclusion": null, "app": {"name": "Other", "slug": "other"}}"#)
        ])
        #expect(try await GitHubClient(token: "t", transport: waiting).actionsJob(ref).steps == nil)
        let other = try await GitHubClient(token: "t", transport: waiting).checkRun(ref)
        #expect(!other.isActionsJob && other.state == .pending && other.output == nil)
    }

    @Test func startsAJobAgainCancelsARunAndFindsTheNewAttempt() async throws {
        let ref = CheckRef(repository: "octo/revue", id: 5, isActionsJob: true)
        let transport = StubTransport(replies: [
            "/repos/octo/revue/actions/jobs/5/rerun": .init(status: 201, body: "{}"),
            "/repos/octo/revue/actions/runs/77/cancel": .init(status: 202, body: "{}"),
            "/repos/octo/revue/actions/runs/77/jobs": .init(body: #"{"total_count": 1, "jobs": [{"id": 6, "name": "build", "run_id": 77, "workflow_name": "CI"}]}"#)
        ])
        let client = GitHubClient(token: "t", transport: transport)
        try await client.rerunJob(ref)
        try await client.cancelRun(77, in: "octo/revue")
        #expect(transport.requests.map(\.httpMethod) == ["POST", "POST"] && transport.requests.allSatisfy { $0.httpBody == nil })

        let jobs = try await client.latestJobs(ofRun: 77, in: "octo/revue")
        #expect(jobs.map(\.id) == [6] && jobs.first?.runId == 77 && jobs.first?.name == "build" && jobs.first?.steps == nil)
        #expect(transport.requests.last?.url?.query()?.contains("filter=latest") == true)

        // A token without write access to Actions is refused, and that is an error to show.
        let refused = StubTransport(replies: ["/repos/octo/revue/actions/jobs/5/rerun": .init(status: 403, body: #"{"message": "Resource not accessible by personal access token"}"#)])
        await #expect(throws: GitHubError.http(status: 403, message: "Resource not accessible by personal access token")) {
            try await GitHubClient(token: "t", transport: refused).rerunJob(ref)
        }
    }

    @Test func aCommitWithoutChecksIsEmptyAndARefusalIsAnError() async throws {
        let empty = StubTransport(replies: [
            "/repos/octo/revue/commits/abc/check-runs": .init(body: #"{"total_count": 0, "check_runs": []}"#),
            "/repos/octo/revue/commits/abc/status": .init(body: #"{"state": "pending", "statuses": []}"#)
        ])
        #expect(try await GitHubClient(token: "t", transport: empty).checks(of: "octo/revue", sha: "abc").isEmpty)

        let refused = StubTransport(replies: [
            "/repos/octo/revue/commits/abc/check-runs": .init(body: #"{"total_count": 0, "check_runs": []}"#),
            "/repos/octo/revue/commits/abc/status": .init(status: 403, body: #"{"message": "Forbidden"}"#)
        ])
        await #expect(throws: GitHubError.http(status: 403, message: "Forbidden")) {
            try await GitHubClient(token: "t", transport: refused).checks(of: "octo/revue", sha: "abc")
        }
    }

    @Test func aReleaseShowsTheJobsOfTheWorkflowsItStarted() async throws {
        let runs = """
        {"total_count": 2, "workflow_runs": [
          {"id": 5, "name": "Release", "head_branch": "v1.0.0", "status": "in_progress", "conclusion": null, "html_url": "https://github.com/octo/revue/actions/runs/5"},
          {"id": 6, "name": "Notify", "head_branch": "v1.0.0", "status": "queued", "conclusion": null, "html_url": "https://github.com/octo/revue/actions/runs/6"}]}
        """
        let jobs = """
        {"jobs": [{"id": 50, "name": "build", "run_id": 5, "workflow_name": "Release", "status": "completed", "conclusion": "success",
                   "started_at": "2026-12-01T10:00:00Z", "completed_at": "2026-12-01T10:05:00Z", "steps": []},
                  {"id": 51, "name": "sign", "run_id": 5, "workflow_name": "Release", "status": "in_progress", "conclusion": null}]}
        """
        let transport = StubTransport(replies: [
            "/repos/octo/revue/actions/runs": .init(body: runs),
            "/repos/octo/revue/actions/runs/5/jobs": .init(body: jobs),
            "/repos/octo/revue/actions/runs/6/jobs": .init(body: #"{"jobs": []}"#)
        ])
        let checks = try await GitHubClient(token: "t", transport: transport).releaseChecks(in: "octo/revue", tag: "v1.0.0")

        #expect(checks.map(\.name) == ["build", "sign", "Notify"])
        #expect(checks.map(\.state) == [.success, .pending, .pending])
        #expect(checks[0].run == Check.Run(id: 50, isActionsJob: true) && checks[0].detail == "Release")
        // A workflow without jobs yet is a row that only links to GitHub.
        #expect(checks[2].run == nil && checks[2].url?.absoluteString == "https://github.com/octo/revue/actions/runs/6")
        let query = try #require(transport.requests.first?.url?.query(percentEncoded: false))
        #expect(query.contains("event=release") && query.contains("branch=v1.0.0"))
    }

    @Test func releaseRunsAreGroupedByTagAndNoRunsAreNothing() async throws {
        let runs = """
        {"workflow_runs": [
          {"id": 5, "name": "Release", "head_branch": "v1.1.0", "status": "completed", "conclusion": "failure"},
          {"id": 4, "name": "Notify", "head_branch": "v1.1.0", "status": "completed", "conclusion": "success"},
          {"id": 3, "name": "Release", "head_branch": "v1.0.0", "status": "completed", "conclusion": "success"}]}
        """
        let transport = StubTransport(sequences: ["/repos/octo/revue/actions/runs": [
            .init(body: runs), .init(body: #"{"workflow_runs": []}"#), .init(status: 403, body: #"{"message": "Resource not accessible"}"#)
        ]])
        let client = GitHubClient(token: "t", transport: transport)
        let byTag = try await client.releaseRunsByTag(in: "octo/revue")
        #expect(byTag["v1.1.0"]?.map(\.state) == [.failure, .success] && byTag["v1.0.0"]?.map(\.state) == [.success])
        #expect(transport.requests.first?.url?.query(percentEncoded: false)?.contains("branch=") == false)

        #expect(try await client.releaseChecks(in: "octo/revue", tag: "v2").isEmpty)
        await #expect(throws: (any Error).self) { try await client.releaseChecks(in: "octo/revue", tag: "v2") }
    }
}
