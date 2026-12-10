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
    public let ref: CheckRef
    public private(set) var run: Loadable<CheckRunDetail> = .idle
    public private(set) var annotations: Loadable<[CheckAnnotation]> = .idle
    public private(set) var steps: Loadable<[ActionsJob.Step]> = .idle
    public private(set) var log: Loadable<JobLog.Text> = .idle
    /// The lines the job marked as errors, taken from the log.
    public private(set) var errors: [String] = []

    private let client: GitHubClient

    public init(ref: CheckRef, client: GitHubClient) {
        self.ref = ref
        self.client = client
    }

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
            steps = .loaded(try await client.actionsJob(ref).steps ?? [])
        } catch {
            steps = .failed(error)
        }
    }

    public func loadLog() async {
        guard ref.isActionsJob else { return }
        if log.value == nil { log = .loading }
        do {
            let cleaned = JobLog.clean(try await client.actionsJobLog(ref))
            errors = JobLog.errors(in: cleaned.text)
            log = .loaded(cleaned)
        } catch {
            log = .failed(error)
        }
    }
}
