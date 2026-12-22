import Foundation

/// How one check of a commit ended, or that it has not ended yet.
public enum CheckState: Hashable, Sendable {
    case success, failure, pending, cancelled, skipped, neutral

    /// How GitHub reports a check run, a job and a step: a status, and a conclusion once it is completed.
    public init(status: String, conclusion: String?) {
        // Queued, in progress, waiting: anything that is not finished has no conclusion yet.
        guard status == "completed" else {
            self = .pending
            return
        }
        self = switch conclusion {
        case "success": .success
        case "failure", "timed_out", "action_required", "startup_failure": .failure
        case "cancelled": .cancelled
        case "skipped": .skipped
        default: .neutral
        }
    }
}

/// Identifies a check run without needing the pull request it was opened from.
public struct CheckRef: Hashable, Sendable {
    public let repository: String
    public let id: Int
    /// A GitHub Actions job, which has steps and a log. Other apps only report a summary.
    public let isActionsJob: Bool

    public init(repository: String, id: Int, isActionsJob: Bool) {
        self.repository = repository
        self.id = id
        self.isActionsJob = isActionsJob
    }
}

/// One check of a commit: a GitHub Actions job, a check of another app, or a commit status
/// reported the older way. The screen does not care which.
public struct Check: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let state: CheckState
    /// The app that ran it, or what a commit status says about itself.
    public let detail: String?
    /// The page with the log or the report.
    public let url: URL?
    /// The check run to open inside the app. Nil for a commit status, which has nothing more to show.
    public let run: Run?
    /// When it ran. A commit status and a check that has not started carry neither.
    public let startedAt: Date?
    public let completedAt: Date?

    public struct Run: Equatable, Sendable {
        public let id: Int
        public let isActionsJob: Bool

        public init(id: Int, isActionsJob: Bool) {
            self.id = id
            self.isActionsJob = isActionsJob
        }
    }

    public init(id: String, name: String, state: CheckState, detail: String? = nil, url: URL? = nil, run: Run? = nil,
                startedAt: Date? = nil, completedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.detail = detail
        self.url = url
        self.run = run
        self.startedAt = startedAt
        self.completedAt = completedAt
    }
}

struct CheckRunList: Decodable {
    struct Run: Decodable {
        struct App: Decodable {
            let name: String
            let slug: String?
        }

        let id: Int
        let name: String
        let status: String
        let conclusion: String?
        let htmlUrl: URL?
        let app: App?
        let startedAt: Date?
        let completedAt: Date?

        var check: Check {
            Check(id: "run-\(id)", name: name, state: CheckState(status: status, conclusion: conclusion), detail: app?.name,
                  url: htmlUrl, run: Check.Run(id: id, isActionsJob: app?.slug == CheckRunDetail.actionsSlug),
                  startedAt: startedAt, completedAt: completedAt)
        }

    }

    let checkRuns: [Run]
}

struct CombinedStatus: Decodable {
    struct Status: Decodable {
        let id: Int
        let context: String
        let state: String
        let description: String?
        let targetUrl: URL?

        var check: Check {
            let state: CheckState = switch state {
            case "success": .success
            case "failure", "error": .failure
            default: .pending
            }
            return Check(id: "status-\(id)", name: context, state: state, detail: description, url: targetUrl)
        }
    }

    let statuses: [Status]
}

extension GitHubClient {
    /// Every check of a commit: check runs first, then commit statuses. The first 100 of each.
    public func checks(of repository: String, sha: String) async throws -> [Check] {
        let size = [URLQueryItem(name: "per_page", value: "100")]
        async let runs: CheckRunList = get("repos/\(repository)/commits/\(sha)/check-runs", query: size).value
        async let statuses: CombinedStatus = get("repos/\(repository)/commits/\(sha)/status", query: size).value
        return try await Check.current(runs.checkRuns.map(\.check)) + statuses.statuses.map(\.check)
    }
}

extension GitHubClient {
    /// The workflow runs a release started, newest first. For one tag, or the newest hundred of the repository.
    private func releaseRuns(in repository: String, tag: String?) async throws -> [WorkflowRunList.Run] {
        var query = [URLQueryItem(name: "event", value: "release"), URLQueryItem(name: "per_page", value: "100")]
        // A run started by a release names the tag as its branch.
        if let tag { query.append(URLQueryItem(name: "branch", value: tag)) }
        let list: WorkflowRunList = try await get("repos/\(repository)/actions/runs", query: query).value
        return list.workflowRuns
    }

    /// What publishing a release set off: the jobs of the workflows it started, at most ten workflows.
    /// A workflow that has no jobs yet stands in for them. Empty when the release starts nothing.
    public func releaseChecks(in repository: String, tag: String) async throws -> [Check] {
        var checks: [Check] = []
        for run in try await releaseRuns(in: repository, tag: tag).prefix(10) {
            let jobs = try await latestJobs(ofRun: run.id, in: repository)
            checks += jobs.isEmpty ? [run.check] : jobs.map(\.check)
        }
        return checks
    }

    /// The workflows the newest releases started, by tag, from one request: for the rows of a list.
    public func releaseRunsByTag(in repository: String) async throws -> [String: [Check]] {
        Dictionary(grouping: try await releaseRuns(in: repository, tag: nil)) { $0.headBranch ?? "" }
            .mapValues { $0.map(\.check) }
    }
}

extension Check {
    /// Leaves out the runs that were run again. A commit keeps every run it ever had, so a job that failed
    /// and then passed after "Re-run" or after the pull request was reopened would count as failed for ever.
    /// A run is superseded when a run of the same name by the same app started after it had finished;
    /// two jobs that merely share a name in different workflows run side by side and both stay.
    static func current(_ checks: [Check]) -> [Check] {
        checks.filter { check in
            guard let finished = check.completedAt else { return true }
            return !checks.contains { other in
                guard other.id != check.id, other.name == check.name, other.detail == check.detail,
                      let started = other.startedAt else { return false }
                return started >= finished
            }
        }
    }
}

/// One check run in full: what it is, how it ended and what it reported about itself.
public struct CheckRunDetail: Decodable, Equatable, Sendable {
    static let actionsSlug = "github-actions"

    public struct Output: Decodable, Equatable, Sendable {
        public let title: String?
        /// Markdown.
        public let summary: String?
        public let text: String?
    }

    public struct App: Decodable, Equatable, Sendable {
        public let name: String
        public let slug: String?
    }

    public let id: Int
    public let name: String
    public let status: String
    public let conclusion: String?
    public let startedAt: Date?
    public let completedAt: Date?
    public let htmlUrl: URL?
    public let output: Output?
    public let app: App?

    public var state: CheckState { CheckState(status: status, conclusion: conclusion) }
    public var isActionsJob: Bool { app?.slug == Self.actionsSlug }
}

/// A problem a check points at: a compiler error, a failed test, a warning.
public struct CheckAnnotation: Decodable, Equatable, Sendable {
    public let path: String
    public let startLine: Int?
    /// "failure", "warning" or "notice".
    public let annotationLevel: String?
    public let title: String?
    public let message: String?
}

/// A GitHub Actions job: its steps in order.
public struct ActionsJob: Decodable, Equatable, Sendable {
    public struct Step: Decodable, Equatable, Identifiable, Sendable {
        public let number: Int
        public let name: String
        public let status: String
        public let conclusion: String?
        public let startedAt: Date?
        public let completedAt: Date?

        public var id: Int { number }
        public var state: CheckState { CheckState(status: status, conclusion: conclusion) }
    }

    public let id: Int
    public let name: String?
    /// The workflow run the job belongs to. A run is what gets cancelled.
    public let runId: Int?
    public let workflowName: String?
    /// A job that has not started yet reports no steps.
    public let steps: [Step]?
    public let status: String?
    public let conclusion: String?
    public let startedAt: Date?
    public let completedAt: Date?
    public let htmlUrl: URL?

    /// The job as a row of a list of checks. It opens like the check run of the same id.
    var check: Check {
        Check(id: "run-\(id)", name: name ?? "Job", state: CheckState(status: status ?? "queued", conclusion: conclusion),
              detail: workflowName, url: htmlUrl, run: Check.Run(id: id, isActionsJob: true), startedAt: startedAt, completedAt: completedAt)
    }
}

/// One run of a workflow, as far as a release needs it.
struct WorkflowRunList: Decodable {
    struct Run: Decodable {
        let id: Int
        let name: String?
        /// The tag, for a run that a release started.
        let headBranch: String?
        let status: String
        let conclusion: String?
        let htmlUrl: URL?
        let runStartedAt: Date?

        /// The run as one row: what is shown while it has no jobs yet, and what a list row sums up.
        var check: Check {
            Check(id: "workflow-\(id)", name: name ?? "Workflow", state: CheckState(status: status, conclusion: conclusion),
                  detail: "GitHub Actions", url: htmlUrl, startedAt: runStartedAt)
        }
    }

    let workflowRuns: [Run]
}

struct ActionsJobList: Decodable {
    let jobs: [ActionsJob]
}

extension GitHubClient {
    public func checkRun(_ ref: CheckRef) async throws -> CheckRunDetail {
        try await get("repos/\(ref.repository)/check-runs/\(ref.id)").value
    }

    /// The first 100 annotations of a check run.
    public func annotations(of ref: CheckRef) async throws -> [CheckAnnotation] {
        try await get("repos/\(ref.repository)/check-runs/\(ref.id)/annotations", query: [URLQueryItem(name: "per_page", value: "100")]).value
    }

    /// The Actions job behind a check run. The two share their id.
    public func actionsJob(_ ref: CheckRef) async throws -> ActionsJob {
        try await get("repos/\(ref.repository)/actions/jobs/\(ref.id)").value
    }

    /// The jobs of the newest attempt of a workflow run, at most 100. A job that was started again
    /// is a new job with a new id; this is where it is found.
    public func latestJobs(ofRun runID: Int, in repository: String) async throws -> [ActionsJob] {
        let query = [URLQueryItem(name: "filter", value: "latest"), URLQueryItem(name: "per_page", value: "100")]
        let list: ActionsJobList = try await get("repos/\(repository)/actions/runs/\(runID)/jobs", query: query).value
        return list.jobs
    }

    /// Starts a finished job again, with the jobs that depend on it. Needs write access to Actions.
    public func rerunJob(_ ref: CheckRef) async throws {
        try await post("repos/\(ref.repository)/actions/jobs/\(ref.id)/rerun")
    }

    /// Stops a workflow run with every job in it. GitHub only accepts the request; the jobs stop a little later.
    public func cancelRun(_ runID: Int, in repository: String) async throws {
        try await post("repos/\(repository)/actions/runs/\(runID)/cancel")
    }

    /// The whole log of a job as text. GitHub keeps logs for a limited time and answers 404 or 410 after that.
    public func actionsJobLog(_ ref: CheckRef) async throws -> String {
        let data = try await getData("repos/\(ref.repository)/actions/jobs/\(ref.id)/logs", accept: "application/vnd.github+json")
        return String(decoding: data, as: UTF8.self)
    }
}
