import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct CheckStoreTests {
    private let run = #"{"id": 5, "name": "build", "status": "completed", "conclusion": "failure", "app": {"name": "GitHub Actions", "slug": "github-actions"}}"#
    private let job = #"{"id": 5, "workflow_name": "CI", "steps": [{"number": 1, "name": "Build", "status": "completed", "conclusion": "failure", "started_at": null, "completed_at": null}]}"#

    @Test func theLogLosesItsTimestampsAndKeepsEverythingElse() {
        let raw = "\u{FEFF}2026-12-10T10:00:00.1234567Z ##[group]Run build\r\n2026-12-10T10:00:01.0000000Z   indented line\r\nno timestamp here\n2026-12-10T10:00:02.0000000Z \n"
        #expect(JobLog.clean(raw) == .init(text: "##[group]Run build\n  indented line\nno timestamp here\n", isTruncated: false))
        #expect(JobLog.clean("") == .init(text: "", isTruncated: false))
        // A word that only looks a little like a date is not a timestamp.
        #expect(JobLog.clean("Total: 5 passed").text == "Total: 5 passed")
    }

    @Test func aLongLogKeepsItsEndFromAWholeLine() {
        let line = String(repeating: "x", count: 99)
        let raw = (0..<30_000).map { "\($0 % 10)\(line)" }.joined(separator: "\n")
        let cleaned = JobLog.clean(raw)
        #expect(cleaned.isTruncated && cleaned.text.utf16.count <= JobLog.limit)
        #expect(cleaned.text.hasSuffix(line) && cleaned.text.split(separator: "\n").allSatisfy { $0.count == 100 })
    }

    @Test func errorsAreTheLinesTheJobMarkedWithoutRepeats() {
        let log = "ok\n##[error]Process completed with exit code 1.\nSources/A.swift:3: ##[error] Cannot find x \n##[error]\n##[error]Process completed with exit code 1."
        #expect(JobLog.errors(in: log) == ["Process completed with exit code 1.", "Cannot find x"])
        #expect(JobLog.errors(in: "all good").isEmpty)
    }

    @Test func anActionsJobLoadsItsStepsLogAndErrors() async {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/check-runs/5": .init(body: run),
            "/repos/octo/revue/check-runs/5/annotations": .init(body: "[]"),
            "/repos/octo/revue/actions/jobs/5": .init(body: job),
            "/repos/octo/revue/actions/jobs/5/logs": .init(body: "2026-12-10T10:00:00.0000000Z Building\n2026-12-10T10:00:01.0000000Z ##[error]It broke\n")
        ])
        let store = CheckStore(ref: CheckRef(repository: "octo/revue", id: 5, isActionsJob: true), client: GitHubClient(token: "t", transport: transport))
        await store.load()

        #expect(store.run.value?.state == .failure && store.annotations.value?.isEmpty == true)
        #expect(store.steps.value?.map(\.name) == ["Build"])
        #expect(store.log.value?.text == "Building\n##[error]It broke" && store.errors == ["It broke"])
    }

    @Test func anExpiredLogLeavesTheStepsAndAnotherAppAsksForNoJob() async {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/check-runs/5": .init(body: run),
            "/repos/octo/revue/check-runs/5/annotations": .init(status: 403, body: #"{"message": "Forbidden"}"#),
            "/repos/octo/revue/actions/jobs/5": .init(body: job),
            "/repos/octo/revue/actions/jobs/5/logs": .init(status: 410, body: #"{"message": "Gone"}"#)
        ])
        let client = GitHubClient(token: "t", transport: transport)
        let store = CheckStore(ref: CheckRef(repository: "octo/revue", id: 5, isActionsJob: true), client: client)
        await store.load()
        #expect(store.log.error as? GitHubError == .http(status: 410, message: "Gone") && store.errors.isEmpty)
        #expect(store.steps.value?.count == 1 && store.annotations.error != nil && store.run.value != nil)

        let other = CheckStore(ref: CheckRef(repository: "octo/revue", id: 5, isActionsJob: false), client: client)
        let before = transport.requests.count
        await other.load()
        #expect(other.steps.value == nil && other.log.value == nil && other.run.value != nil)
        #expect(transport.requests.count == before + 2)

        let missing = CheckStore(ref: CheckRef(repository: "octo/revue", id: 9, isActionsJob: true), client: client)
        await missing.load()
        #expect(missing.run.error != nil && missing.steps.value == nil)
    }

    @Test func aRunningJobHasNoLogYetAndIsLookedAtAgainUntilItFinishes() async {
        let running = #"{"id": 5, "name": "build", "status": "in_progress", "conclusion": null, "app": {"name": "GitHub Actions", "slug": "github-actions"}}"#
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/check-runs/5": [.init(body: running), .init(body: run)],
            "/repos/octo/revue/check-runs/5/annotations": [.init(body: "[]")],
            "/repos/octo/revue/actions/jobs/5": [.init(body: #"{"id": 5, "name": "build", "run_id": 77, "steps": []}"#)],
            "/repos/octo/revue/actions/jobs/5/logs": [.init(body: "2026-12-10T10:00:00.0000000Z Done\n")]
        ])
        func logRequests() -> Int { transport.requests.filter { $0.url?.path.hasSuffix("/logs") == true }.count }
        let store = CheckStore(ref: CheckRef(repository: "octo/revue", id: 5, isActionsJob: true), client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.isRunning && store.canCancel && !store.canRerun)
        #expect(store.log.value == nil && !store.log.isLoading && logRequests() == 0)

        await store.refreshIfRunning()
        #expect(!store.isRunning && store.canRerun && !store.canCancel && store.log.value?.text == "Done")
        let before = transport.requests.count
        await store.refreshIfRunning()
        #expect(transport.requests.count == before)
    }

    @Test func aJobStartedAgainMovesTheScreenToItsNewAttempt() async {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/check-runs/5": .init(body: run),
            "/repos/octo/revue/check-runs/5/annotations": .init(body: "[]"),
            "/repos/octo/revue/actions/jobs/5": .init(body: #"{"id": 5, "name": "build", "run_id": 77, "steps": []}"#),
            "/repos/octo/revue/actions/jobs/5/logs": .init(body: "old\n"),
            "/repos/octo/revue/actions/jobs/5/rerun": .init(status: 201, body: "{}"),
            "/repos/octo/revue/actions/runs/77/jobs": .init(body: #"{"total_count": 2, "jobs": [{"id": 8, "name": "lint", "run_id": 77}, {"id": 9, "name": "build", "run_id": 77}]}"#),
            "/repos/octo/revue/check-runs/9": .init(body: #"{"id": 9, "name": "build", "status": "queued", "conclusion": null, "app": {"name": "GitHub Actions", "slug": "github-actions"}}"#),
            "/repos/octo/revue/check-runs/9/annotations": .init(body: "[]"),
            "/repos/octo/revue/actions/jobs/9": .init(body: #"{"id": 9, "name": "build", "run_id": 77}"#)
        ])
        let store = CheckStore(ref: CheckRef(repository: "octo/revue", id: 5, isActionsJob: true), client: GitHubClient(token: "t", transport: transport))
        await store.load()
        #expect(store.errors.isEmpty && store.log.value?.text == "old")

        await store.rerun()
        #expect(store.ref.id == 9 && store.isRunning && store.log.value == nil && store.steps.value?.isEmpty == true)
        #expect(!store.restartedElsewhere && store.sender.error == nil)
        #expect(transport.requests.contains { $0.httpMethod == "POST" && $0.url?.path == "/repos/octo/revue/actions/jobs/5/rerun" })
    }

    @Test func aNewAttemptThatIsNotListedYetAndARefusalAreBothSaid() async {
        let replies: [String: StubTransport.Reply] = [
            "/repos/octo/revue/check-runs/5": .init(body: run),
            "/repos/octo/revue/check-runs/5/annotations": .init(body: "[]"),
            "/repos/octo/revue/actions/jobs/5": .init(body: #"{"id": 5, "name": "build", "run_id": 77, "steps": []}"#),
            "/repos/octo/revue/actions/jobs/5/logs": .init(body: "old\n"),
            "/repos/octo/revue/actions/runs/77/jobs": .init(body: #"{"total_count": 1, "jobs": [{"id": 5, "name": "build", "run_id": 77}]}"#)
        ]
        let ref = CheckRef(repository: "octo/revue", id: 5, isActionsJob: true)
        let accepted = StubTransport(replies: replies.merging(["/repos/octo/revue/actions/jobs/5/rerun": .init(status: 201, body: "{}")]) { $1 })
        let store = CheckStore(ref: ref, client: GitHubClient(token: "t", transport: accepted))
        await store.load()
        await store.rerun()
        #expect(store.restartedElsewhere && store.ref.id == 5 && store.log.value?.text == "old")

        let refused = StubTransport(replies: replies.merging(["/repos/octo/revue/actions/jobs/5/rerun": .init(status: 403, body: #"{"message": "Forbidden"}"#)]) { $1 })
        let denied = CheckStore(ref: ref, client: GitHubClient(token: "t", transport: refused))
        await denied.load()
        await denied.rerun()
        #expect(denied.sender.error as? GitHubError == .http(status: 403, message: "Forbidden") && !denied.restartedElsewhere)
        #expect(!refused.requests.contains { $0.url?.path.hasSuffix("/runs/77/jobs") == true })

        // A check of another app and a job that was never loaded have nothing to start again or cancel.
        let other = CheckStore(ref: CheckRef(repository: "octo/revue", id: 5, isActionsJob: false), client: GitHubClient(token: "t", transport: accepted))
        await other.load()
        let asked = accepted.requests.count
        await other.rerun()
        await other.cancel()
        #expect(!other.canRerun && !other.canCancel && accepted.requests.count == asked)
    }

    @Test func cancellingStopsTheWholeRunAndLoadsTheJobAgain() async {
        let running = #"{"id": 5, "name": "build", "status": "in_progress", "conclusion": null, "app": {"name": "GitHub Actions", "slug": "github-actions"}}"#
        let cancelled = #"{"id": 5, "name": "build", "status": "completed", "conclusion": "cancelled", "app": {"name": "GitHub Actions", "slug": "github-actions"}}"#
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/check-runs/5": [.init(body: running), .init(body: cancelled)],
            "/repos/octo/revue/check-runs/5/annotations": [.init(body: "[]")],
            "/repos/octo/revue/actions/jobs/5": [.init(body: #"{"id": 5, "name": "build", "run_id": 77, "steps": []}"#)],
            "/repos/octo/revue/actions/jobs/5/logs": [.init(body: "stopped\n")],
            "/repos/octo/revue/actions/runs/77/cancel": [.init(status: 202, body: "{}")]
        ])
        let store = CheckStore(ref: CheckRef(repository: "octo/revue", id: 5, isActionsJob: true), client: GitHubClient(token: "t", transport: transport))
        await store.load()
        await store.cancel()
        #expect(transport.requests.contains { $0.httpMethod == "POST" && $0.url?.path == "/repos/octo/revue/actions/runs/77/cancel" })
        #expect(store.run.value?.state == .cancelled && !store.canCancel && store.canRerun)
    }
}
