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

    /// Without the timestamp GitHub puts in front of every line, the byte order mark and the codes that
    /// color a terminal.
    public static func clean(_ raw: String) -> Text {
        // "ESC[31m" and its kind: colors and cursor moves. Most logs hold none, so they are looked for first.
        let raw = raw.contains("\u{1B}") ? raw.replacing(#/\x1B\[[0-9;?]*[ -/]*[@-~]/#, with: "") : raw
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

    /// What a line is, as the runner marked it with "##[...]" in front.
    public enum Mark: Equatable, Sendable { case plain, error, warning, notice, command, debug, group }

    /// One line as it is shown: its text without the marker, and the group it is folded with.
    public struct Line: Equatable, Sendable {
        public let text: String
        public let mark: Mark
        /// The index of the line that heads the group this one is in. Nil for a line outside every group,
        /// and for a heading.
        public let group: Int?

        public init(text: String, mark: Mark = .plain, group: Int? = nil) {
            self.text = text
            self.mark = mark
            self.group = group
        }
    }

    /// The lines of a cleaned log. "##[group]Title" heads a group that runs to its "##[endgroup]", or to the
    /// end of the log when the runner never closed it. A group inside a group stays inside the outer one,
    /// with its title as an ordinary line: the screen folds one level.
    public static func parse(_ cleaned: String) -> [Line] {
        guard !cleaned.isEmpty else { return [] }
        var lines: [Line] = []
        var group: Int?
        var depth = 0
        for raw in cleaned.split(separator: "\n", omittingEmptySubsequences: false) {
            let start = raw.drop { $0 == " " || $0 == "\t" }
            if start.hasPrefix(groupMarker) {
                let title = start.dropFirst(groupMarker.count).trimmingCharacters(in: .whitespaces)
                if depth == 0 {
                    group = lines.count
                    lines.append(Line(text: title.isEmpty ? "Group" : title, mark: .group))
                } else {
                    lines.append(Line(text: title.isEmpty ? "Group" : title, group: group))
                }
                depth += 1
            } else if start.hasPrefix(endGroupMarker) {
                // An end without a beginning closes nothing.
                if depth > 0 { depth -= 1 }
                if depth == 0 { group = nil }
            } else if let marker = markers.first(where: { start.hasPrefix($0.text) }) {
                lines.append(Line(text: String(start.dropFirst(marker.text.count)), mark: marker.mark, group: group))
            } else if raw.contains(errorMarker) {
                // The runner sometimes writes the marker after its own prefix. `errors` counts such a line too.
                lines.append(Line(text: String(raw.replacing(errorMarker, with: "")), mark: .error, group: group))
            } else {
                lines.append(Line(text: String(raw), group: group))
            }
        }
        return lines
    }

    /// The groups that start unfolded: those the failure is in. Everything else is read on demand.
    public static func openAtStart(_ lines: [Line]) -> Set<Int> {
        Set(lines.filter { $0.mark == .error }.compactMap(\.group))
    }

    /// The indexes of the lines on screen: every heading and loose line, and the lines of the unfolded groups.
    public static func visible(_ lines: [Line], open: Set<Int>) -> [Int] {
        lines.indices.filter { index in lines[index].group.map(open.contains) ?? true }
    }

    /// Where a failed job is opened: its first error. Nil when the log marks none.
    public static func firstError(in lines: [Line]) -> Int? {
        lines.firstIndex { $0.mark == .error }
    }

    /// The line of the log one of `errors` stands on, to go to it. Nil when the log no longer holds it.
    public static func line(of error: String, in lines: [Line]) -> Int? {
        lines.firstIndex { $0.mark == .error && $0.text.trimmingCharacters(in: .whitespaces) == error }
    }

    /// The log as a text view shows it: the lines on screen as one text, and what each row of it is.
    public struct Shown: Equatable, Sendable {
        public let text: String
        /// For each row of `text`, the index of its line in the parsed log.
        public let rows: [Int]
        /// For each row of `text`, what the line is.
        public let marks: [Mark]

        public static let empty = Shown(text: "", rows: [], marks: [])
    }

    /// A heading starts with an arrow that says whether its group is unfolded, a command with "$ ".
    public static func shown(_ lines: [Line], open: Set<Int>) -> Shown {
        let rows = visible(lines, open: open)
        let text = rows.map { index -> String in
            let line = lines[index]
            switch line.mark {
            case .group: return (open.contains(index) ? "\u{25BE} " : "\u{25B8} ") + line.text
            case .command: return "$ " + line.text
            default: return line.text
            }
        }.joined(separator: "\n")
        return Shown(text: text, rows: rows, marks: rows.map { lines[$0].mark })
    }

    private static let groupMarker = "##[group]"
    private static let endGroupMarker = "##[endgroup]"
    private static let errorMarker = "##[error]"
    private static let markers: [(text: String, mark: Mark)] = [
        (errorMarker, .error), ("##[warning]", .warning), ("##[notice]", .notice), ("##[command]", .command),
        ("[command]", .command), ("##[debug]", .debug)
    ]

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

/// A row of a text a screen is asked to bring into view. `serial` grows with every request, so asking for
/// the same row twice scrolls twice.
public struct RowFocus: Equatable, Sendable {
    public let row: Int
    public let serial: Int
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
    /// The log by lines, the groups of it that are unfolded and the text that makes on screen.
    public private(set) var lines: [JobLog.Line] = []
    public private(set) var openGroups: Set<Int> = []
    public private(set) var shownLog = JobLog.Shown.empty
    /// The row of the shown log to bring into view: the first error when the log arrives, then whatever
    /// error was picked from the list.
    public private(set) var logFocus: RowFocus?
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
            let parsed = JobLog.parse(cleaned.text)
            // A refresh that brings the same log leaves what was folded and unfolded by hand alone.
            if parsed != lines {
                lines = parsed
                show(open: JobLog.openAtStart(parsed))
                if let first = JobLog.firstError(in: parsed) { focus(onLine: first) }
            }
            log = .loaded(cleaned)
        } catch {
            log = .failed(error)
        }
    }

    // MARK: The log on screen

    /// Folds or unfolds the group whose heading stands on this row of the shown log. Any other row does nothing.
    public func toggleGroup(atRow row: Int) {
        guard shownLog.rows.indices.contains(row), shownLog.marks[row] == .group else { return }
        show(open: openGroups.symmetricDifference([shownLog.rows[row]]))
    }

    /// Brings one of `errors` into view, unfolding its group. Does nothing when the log no longer holds it.
    public func reveal(error: String) {
        guard let line = JobLog.line(of: error, in: lines) else { return }
        if let group = lines[line].group, !openGroups.contains(group) { show(open: openGroups.union([group])) }
        focus(onLine: line)
    }

    private func show(open: Set<Int>) {
        openGroups = open
        shownLog = JobLog.shown(lines, open: open)
    }

    private func focus(onLine line: Int) {
        guard let row = shownLog.rows.firstIndex(of: line) else { return }
        logFocus = RowFocus(row: row, serial: (logFocus?.serial ?? 0) + 1)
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
        lines = []
        show(open: [])
        logFocus = nil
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
