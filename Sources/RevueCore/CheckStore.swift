import Foundation
import GitHubAPI

/// Turns the log of a job into something to read.
public enum JobLog {
    /// The most text the log view is given, in UTF-16 units. A longer log keeps its end, where a failure is.
    public static let limit = 2_000_000

    public struct Text: Equatable, Sendable {
        public let text: String
        /// The beginning was cut off because the log is longer than `limit`.
        public let isTruncated: Bool
    }

    /// Without the timestamp GitHub puts in front of every line, and without the byte order mark.
    public static func clean(_ raw: String) -> Text {
        // By any line break: to Swift a carriage return with a line feed is one character, not a line feed.
        var lines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line -> Substring in
            withoutTimestamp(line.hasPrefix("\u{FEFF}") ? line.dropFirst() : line)
        }
        if lines.last?.isEmpty == true { lines.removeLast() }
        let text = lines.joined(separator: "\n")
        let units = text.utf16
        guard units.count > limit else { return Text(text: text, isTruncated: false) }
        // Cut at a line start, so the first line shown is a whole one.
        let tail = String(text[units.index(units.endIndex, offsetBy: -limit)...])
        let whole = tail.firstIndex(of: "\n").map { String(tail[tail.index(after: $0)...]) } ?? tail
        return Text(text: whole, isTruncated: true)
    }

    /// What the job itself marked as an error, in order, without repeats.
    public static func errors(in cleaned: String) -> [String] {
        var seen = Set<String>()
        return cleaned.split(separator: "\n").compactMap { line -> String? in
            guard let range = line.range(of: "##[error]") else { return nil }
            let message = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
            return message.isEmpty || !seen.insert(message).inserted ? nil : message
        }
    }

    /// Why the log is not on screen, for the person reading. 404 and 410 are how GitHub says that it no
    /// longer keeps the log.
    public static func unavailable(_ error: any Error) -> String {
        switch error {
        case GitHubError.http(status: 404, _), GitHubError.http(status: 410, _):
            "GitHub no longer keeps the log of this job, or the token may not read Actions."
        default:
            ErrorText.describe(error)
        }
    }

    /// "2026-12-10T11:22:33.1234567Z text" becomes "text". A line that does not start like that is left alone.
    private static func withoutTimestamp(_ line: Substring) -> Substring {
        guard let space = line.firstIndex(of: " ") else { return line }
        let stamp = line[..<space]
        guard stamp.count >= 20, stamp.hasSuffix("Z"), stamp.dropFirst(4).hasPrefix("-"), stamp.contains("T") else { return line }
        return line[line.index(after: space)...]
    }
}

/// Everything the check screen shows. Each part loads and fails on its own: a job whose log
/// expired still has its steps, and a check of another app has only what it reported.
@MainActor
@Observable
public final class CheckStore {
    /// Changes when the job is started again: the new attempt is a new job.
    public private(set) var ref: CheckRef
    public private(set) var run: Loadable<CheckRunDetail> = .idle
    public private(set) var annotations: Loadable<[CheckAnnotation]> = .idle
    public private(set) var steps: Loadable<[ActionsJob.Step]> = .idle
    /// Idle while the job is running: GitHub has no log to give until it finishes.
    public private(set) var log: Loadable<JobLog.Text> = .idle
    /// The lines the job marked as errors, taken from the log.
    public private(set) var errors: [String] = []
    /// True when the job was started again and its new attempt could not be found yet.
    public private(set) var restartedElsewhere = false
    public let sender = ChangeSender()

    private let client: GitHubClient
    /// The workflow run of the job, known once the steps are loaded.
    private var runID: Int?

    public init(ref: CheckRef, client: GitHubClient) {
        self.ref = ref
        self.client = client
    }

    public var isRunning: Bool { run.value?.state == .pending }
    /// Only a finished job can be started again.
    public var canRerun: Bool { ref.isActionsJob && run.value != nil && !isRunning }
    public var canCancel: Bool { ref.isActionsJob && isRunning && runID != nil }

    public func load() async {
        if run.value == nil { run = .loading }
        do {
            run = .loaded(try await client.checkRun(ref))
        } catch {
            run = .failed(error)
            return
        }
        async let annotationsLoad: Void = loadAnnotations()
        async let stepsLoad: Void = loadSteps()
        async let logLoad: Void = loadLog()
        _ = await (annotationsLoad, stepsLoad, logLoad)
    }

    /// Called every few seconds while the screen is open. Does nothing once the job has finished.
    public func refreshIfRunning() async {
        guard isRunning else { return }
        await load()
    }

    private func loadAnnotations() async {
        if annotations.value == nil { annotations = .loading }
        do {
            annotations = .loaded(try await client.annotations(of: ref))
        } catch {
            annotations = .failed(error)
        }
    }

    private func loadSteps() async {
        guard ref.isActionsJob else { return }
        if steps.value == nil { steps = .loading }
        do {
            let job = try await client.actionsJob(ref)
            runID = job.runId
            steps = .loaded(job.steps ?? [])
        } catch {
            steps = .failed(error)
        }
    }

    public func loadLog() async {
        guard ref.isActionsJob, !isRunning else { return }
        if log.value == nil { log = .loading }
        do {
            let cleaned = JobLog.clean(try await client.actionsJobLog(ref))
            errors = JobLog.errors(in: cleaned.text)
            log = .loaded(cleaned)
        } catch {
            log = .failed(error)
        }
    }

    // MARK: Actions

    /// Starts the job again and moves the screen to its new attempt.
    public func rerun() async {
        guard canRerun, let name = run.value?.name else { return }
        guard await sender.run({ try await self.client.rerunJob(self.ref) }) != nil else { return }
        // Losing this error is right: the job was started, only finding its new attempt failed, and the screen says so.
        let jobs = (try? await latestJobs()) ?? []
        guard let next = jobs.first(where: { $0.name == name && $0.id != ref.id }) else {
            restartedElsewhere = true
            return
        }
        ref = CheckRef(repository: ref.repository, id: next.id, isActionsJob: true)
        run = .idle
        annotations = .idle
        steps = .idle
        log = .idle
        errors = []
        await load()
    }

    /// Stops the whole workflow run this job belongs to.
    public func cancel() async {
        guard canCancel, let runID else { return }
        if await sender.run({ try await self.client.cancelRun(runID, in: self.ref.repository) }) != nil {
            await load()
        }
    }

    private func latestJobs() async throws -> [ActionsJob] {
        guard let runID else { return [] }
        return try await client.latestJobs(ofRun: runID, in: ref.repository)
    }
}
