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

    @Test func groupsFoldAndMarkersBecomeMarks() {
        let lines = JobLog.parse("""
            Current runner version: '2.321.0'
            ##[group]Operating System
            Ubuntu
            24.04
            ##[endgroup]
            ##[command]/usr/bin/git fetch
            [command]/usr/bin/git log
            ##[warning]Node 20 is deprecated
            ##[notice]Cache restored
            ##[debug]Evaluating
            ##[group]Run swift test
              ##[error]Process completed with exit code 1.
            ##[endgroup]
            Cleaning up
            """)
        #expect(lines == [
            .init(text: "Current runner version: '2.321.0'"),
            .init(text: "Operating System", mark: .group),
            .init(text: "Ubuntu", group: 1),
            .init(text: "24.04", group: 1),
            .init(text: "/usr/bin/git fetch", mark: .command),
            .init(text: "/usr/bin/git log", mark: .command),
            .init(text: "Node 20 is deprecated", mark: .warning),
            .init(text: "Cache restored", mark: .notice),
            .init(text: "Evaluating", mark: .debug),
            .init(text: "Run swift test", mark: .group),
            .init(text: "Process completed with exit code 1.", mark: .error, group: 9),
            .init(text: "Cleaning up")
        ])
        // Every error of the list on top is found in the log by its text; one the log does not hold is not.
        #expect(JobLog.errors(in: "##[group]Run\n  ##[error]Process completed with exit code 1.\n##[endgroup]") == ["Process completed with exit code 1."])
        #expect(JobLog.line(of: "Process completed with exit code 1.", in: lines) == 10)
        #expect(JobLog.line(of: "Another failure", in: lines) == nil)
        #expect(JobLog.line(of: "Node 20 is deprecated", in: lines) == nil)
        // Only the group with the failure starts unfolded, and a failed job opens on its first error.
        #expect(JobLog.openAtStart(lines) == [9])
        #expect(JobLog.firstError(in: lines) == 10)
        #expect(JobLog.visible(lines, open: JobLog.openAtStart(lines)) == [0, 1, 4, 5, 6, 7, 8, 9, 10, 11])
        #expect(JobLog.visible(lines, open: []) == [0, 1, 4, 5, 6, 7, 8, 9, 11])
        #expect(JobLog.visible(lines, open: [1, 9]) == Array(lines.indices))
    }

    @Test func aGroupInsideAGroupStaysInTheOuterOneAndAnUnclosedGroupRunsToTheEnd() {
        let nested = JobLog.parse("##[group]Outer\na\n##[group]Inner\nb\n##[endgroup]\nc\n##[endgroup]\nd")
        #expect(nested == [
            .init(text: "Outer", mark: .group), .init(text: "a", group: 0), .init(text: "Inner", group: 0),
            .init(text: "b", group: 0), .init(text: "c", group: 0), .init(text: "d")
        ])
        let unclosed = JobLog.parse("before\n##[group]\nx\ny")
        #expect(unclosed == [.init(text: "before"), .init(text: "Group", mark: .group), .init(text: "x", group: 1), .init(text: "y", group: 1)])
        // An end without a beginning closes nothing and is not shown.
        #expect(JobLog.parse("a\n##[endgroup]\nb") == [.init(text: "a"), .init(text: "b")])
    }

    @Test func anEmptyLogALongLineAndALogWithoutMarksParse() {
        #expect(JobLog.parse("").isEmpty)
        #expect(JobLog.firstError(in: JobLog.parse("all good")) == nil)
        #expect(JobLog.openAtStart(JobLog.parse("all good")).isEmpty)
        let long = String(repeating: "x", count: 50_000)
        #expect(JobLog.parse(long + "\n") == [.init(text: long), .init(text: "")])
        // A marker after the runner's own prefix still makes the line an error, as it does for the list of errors.
        #expect(JobLog.parse("npm ERR! ##[error]boom") == [.init(text: "npm ERR! boom", mark: .error)])
    }

    @Test func terminalColorsAreRemoved() {
        #expect(JobLog.clean("2026-12-10T11:22:33.1234567Z \u{1B}[31mFAILED\u{1B}[0m tests/test_api.py\u{1B}[K").text == "FAILED tests/test_api.py")
        // A bracket that no escape character leads is text of the log.
        #expect(JobLog.clean("array[31m] stays").text == "array[31m] stays")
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

    @Test func theShownLogFoldsGroupsAndPrefixesHeadingsAndCommands() {
        let lines = JobLog.parse("start\n##[group]Set up\na\n##[endgroup]\n##[command]git fetch\n##[group]Run tests\n##[error]It broke\n##[endgroup]")
        let folded = JobLog.shown(lines, open: [])
        #expect(folded.text == "start\n\u{25B8} Set up\n$ git fetch\n\u{25B8} Run tests")
        #expect(folded.rows == [0, 1, 3, 4])
        #expect(folded.marks == [.plain, .group, .command, .group])
        let open = JobLog.shown(lines, open: [4])
        #expect(open.text == "start\n\u{25B8} Set up\n$ git fetch\n\u{25BE} Run tests\nIt broke")
        #expect(open.marks.last == .error && open.rows.last == 5)
        #expect(JobLog.shown([], open: []) == .empty)
    }

    @Test func theLogOpensOnItsFirstErrorAndGroupsFoldByHand() async {
        let log = "##[group]Set up\nready\n##[endgroup]\n##[group]Run tests\nrunning\n##[error]It broke\n##[endgroup]\n##[group]Lint\n##[error]Bad style\n##[endgroup]\ndone"
        let transport = StubTransport(replies: [
            "/repos/octo/revue/check-runs/5": .init(body: run),
            "/repos/octo/revue/check-runs/5/annotations": .init(body: "[]"),
            "/repos/octo/revue/actions/jobs/5": .init(body: job),
            "/repos/octo/revue/actions/jobs/5/logs": .init(body: log)
        ])
        let store = CheckStore(ref: CheckRef(repository: "octo/revue", id: 5, isActionsJob: true), client: GitHubClient(token: "t", transport: transport))
        await store.load()

        // Only the groups with a failure start unfolded, and the first error is brought into view.
        #expect(store.openGroups == [2, 5])
        #expect(store.shownLog.text == "\u{25B8} Set up\n\u{25BE} Run tests\nrunning\nIt broke\n\u{25BE} Lint\nBad style\ndone")
        #expect(store.logFocus == RowFocus(row: 3, serial: 1))

        // A row that is not a heading folds nothing; a heading folds and unfolds its group.
        store.toggleGroup(atRow: 2)
        store.toggleGroup(atRow: 99)
        #expect(store.openGroups == [2, 5])
        store.toggleGroup(atRow: 1)
        #expect(store.openGroups == [5])
        #expect(store.shownLog.text == "\u{25B8} Set up\n\u{25B8} Run tests\n\u{25BE} Lint\nBad style\ndone")
        store.toggleGroup(atRow: 0)
        #expect(store.shownLog.text.hasPrefix("\u{25BE} Set up\nready\n"))

        // An error picked from the list unfolds its group and is brought into view; an unknown one does nothing.
        store.reveal(error: "It broke")
        #expect(store.openGroups == [0, 2, 5])
        #expect(store.logFocus == RowFocus(row: 4, serial: 2))
        store.reveal(error: "Not in the log")
        #expect(store.logFocus?.serial == 2)

        // The same log again keeps what was folded by hand.
        store.toggleGroup(atRow: 0)
        await store.loadLog()
        #expect(store.openGroups == [2, 5] && store.logFocus?.serial == 2)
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
