import Foundation
import GitHubAPI
import Observation

/// One entry of a pull request conversation: a comment or a submitted review.
public struct TimelineEntry: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case comment, approved, changesRequested, reviewed, dismissed
    }

    public let id: String
    public let kind: Kind
    public let author: Owner?
    public let body: String
    public let date: Date
    public let htmlUrl: URL
    /// What to change or delete on GitHub.
    public var commentID: CommentID?

    /// Set for a review; its threads are shown under it.
    public var reviewID: Int? {
        if case .review(let id) = commentID { id } else { nil }
    }
}

/// One line of a pull request conversation: someone asked for a review, added a label, pushed over the branch.
public struct TimelineEvent: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case reviewRequest, label, forcePush, closed, reopened, merged, renamed, assignment, draft, branch, dismissal
    }

    public let id: String
    public let kind: Kind
    public let actor: Owner?
    /// What the actor did, to be read after their name: "added the label bug".
    public let text: String
    public let date: Date
}

/// What the conversation shows after the description, in the order it happened.
public enum TimelineItem: Identifiable, Equatable, Sendable {
    case entry(TimelineEntry)
    /// Commits pushed one after another, shown as one block.
    case commits([CommitSummary])
    case event(TimelineEvent)

    public var id: String {
        switch self {
        case .entry(let entry): entry.id
        case .commits(let commits): "commits-\(commits.first?.sha ?? "")"
        case .event(let event): event.id
        }
    }
}

/// What GitHub says about merging a pull request, for the lines above the merge button.
public enum MergeStanding: Equatable, Sendable {
    /// GitHub has not worked it out yet.
    case checking
    case conflicts, ready
    /// A required review or check is missing.
    case blocked
    case behind
    /// Checks are failing or still running.
    case unstable
    /// Mergeable, in a state this app has no words for.
    case noConflicts

    /// What the merge button says. When rules block the merge it still works for someone who may bypass
    /// them, and this app cannot tell who may, so the button stays and says what pressing it means.
    public var mergeButtonTitle: String { self == .blocked ? "Merge anyway..." : "Merge..." }

    /// `mergeable` and `mergeable_state` of a pull request as GitHub sends them.
    public init(mergeable: Bool?, state: String?) {
        switch (mergeable, state) {
        case (nil, _): self = .checking
        case (false, _): self = .conflicts
        case (true, "clean"): self = .ready
        case (true, "blocked"): self = .blocked
        case (true, "behind"): self = .behind
        case (true, "unstable"): self = .unstable
        case (true, _): self = .noConflicts
        }
    }
}

public enum PullRequestBody {
    /// The description without a first line that only repeats the title as a heading. Many descriptions
    /// start that way, and the title is already printed right above.
    public static func withoutRepeatedTitle(_ body: String, title: String) -> String {
        var lines = body.components(separatedBy: "\n")
        guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return body }
        let line = lines[first].trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("#") else { return body }
        let heading = line.trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespaces)
        guard heading.caseInsensitiveCompare(title.trimmingCharacters(in: .whitespaces)) == .orderedSame else { return body }
        lines.removeSubrange(...first)
        while let next = lines.first, next.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        return lines.joined(separator: "\n")
    }
}

/// The checks of the head commit in one line.
public struct CheckSummary: Equatable, Sendable {
    public let state: CheckState
    public let text: String
    /// The verdict in a few words, for the head of the block: "Some checks failed".
    public let title: String
    /// How many ended how, the kinds that have none left out: "1 failed, 2 running, 5 passed".
    public let counts: String

    /// Nil when the commit has no checks. A failure outweighs a running check, which outweighs success.
    public init?(_ checks: [Check]) {
        guard !checks.isEmpty else { return nil }
        let failed = checks.filter { $0.state == .failure }.count
        let running = checks.filter { $0.state == .pending }.count
        let cancelled = checks.filter { $0.state == .cancelled }.count
        if failed > 0 {
            state = .failure
            text = "\(failed) of \(checks.count) checks failed"
            title = failed == checks.count ? "All checks failed" : "Some checks failed"
        } else if running > 0 {
            state = .pending
            text = "\(running) of \(checks.count) checks still running"
            title = "Checks are still running"
        } else if cancelled > 0 {
            state = .cancelled
            text = "\(cancelled) of \(checks.count) checks cancelled"
            title = "Some checks were cancelled"
        } else {
            state = .success
            text = checks.count == 1 ? "The check passed" : "All \(checks.count) checks passed"
            title = "All checks passed"
        }
        let passed = checks.filter { $0.state == .success }.count
        let skipped = checks.filter { $0.state == .skipped || $0.state == .neutral }.count
        counts = [(failed, "failed"), (running, "running"), (cancelled, "cancelled"), (passed, "passed"), (skipped, "skipped")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
}

/// Where a reviewer stands: their last approval or request for changes.
public struct ReviewVerdict: Identifiable, Equatable, Sendable {
    public let reviewer: Owner
    public let approved: Bool

    public var id: String { reviewer.login }
}

public enum Timeline {
    /// The last verdict of every reviewer, in the order they were given. A review that only comments does
    /// not change a verdict, and one that was dismissed takes it away.
    public static func verdicts(in items: [TimelineItem]) -> [ReviewVerdict] {
        var latest: [(login: String, verdict: ReviewVerdict)] = []
        for case .entry(let entry) in items {
            guard let reviewer = entry.author else { continue }
            let verdict: ReviewVerdict?
            switch entry.kind {
            case .approved: verdict = ReviewVerdict(reviewer: reviewer, approved: true)
            case .changesRequested: verdict = ReviewVerdict(reviewer: reviewer, approved: false)
            case .dismissed: verdict = nil
            case .comment, .reviewed: continue
            }
            latest.removeAll { $0.login == reviewer.login }
            if let verdict { latest.append((reviewer.login, verdict)) }
        }
        return latest.map(\.verdict)
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// Events of one kind that one person made within a minute, one after another, read as one:
    /// four review requests become "requested a review from a, b, c and d".
    static func joined(_ events: [IssueEvent]) -> [[IssueEvent]] {
        let joinable: Set<String> = ["review_requested", "review_request_removed", "labeled", "unlabeled", "assigned", "unassigned"]
        var groups: [[IssueEvent]] = []
        for event in events {
            if let last = groups.last?.last, joinable.contains(event.event), last.event == event.event, last.actor?.login == event.actor?.login,
               abs(event.createdAt.timeIntervalSince(last.createdAt)) <= 60 {
                groups[groups.count - 1].append(event)
            } else {
                groups.append([event])
            }
        }
        return groups
    }

    /// Comments, reviews and commits in the order they happened. Commits with nothing between them
    /// become one block. A commit without a date goes first: it cannot be newer than the pull request.
    public static func items(entries: [TimelineEntry], commits: [CommitSummary], events: [TimelineEvent] = []) -> [TimelineItem] {
        enum Dated {
            case entry(TimelineEntry)
            case commit(CommitSummary)
            case event(TimelineEvent)
        }
        let dated: [(Date, Dated)] = entries.map { ($0.date, .entry($0)) }
            + commits.map { ($0.commit.author?.date ?? .distantPast, .commit($0)) }
            + events.map { ($0.date, .event($0)) }
        var items: [TimelineItem] = []
        // The sort is stable, so commits made in the same second keep the order GitHub gave them.
        for (_, element) in dated.sorted(by: { $0.0 < $1.0 }) {
            switch element {
            case .entry(let entry):
                items.append(.entry(entry))
            case .event(let event):
                items.append(.event(event))
            case .commit(let commit):
                if case .commits(let run) = items.last {
                    items[items.count - 1] = .commits(run + [commit])
                } else {
                    items.append(.commits([commit]))
                }
            }
        }
        return items
    }

    /// The events worth a line in the conversation, worded. Kinds this app does not know are left out.
    public static func events(_ events: [IssueEvent]) -> [TimelineEvent] {
        let merges = events.filter { $0.event == "merged" }.map(\.createdAt)
        return joined(events).compactMap { group -> TimelineEvent? in
            guard let event = group.first else { return nil }
            let described: (TimelineEvent.Kind, String)?
            switch event.event {
            case "review_requested", "review_request_removed":
                let whom = group.compactMap { $0.requestedReviewer?.login ?? $0.requestedTeam.map { "the team \($0.name)" } }
                described = whom.isEmpty ? nil
                    : (.reviewRequest, event.event == "review_requested" ? "requested a review from \(list(whom))" : "removed the review request for \(list(whom))")
            case "labeled", "unlabeled":
                let names = group.compactMap { $0.label?.name }
                let noun = names.count == 1 ? "label" : "labels"
                described = names.isEmpty ? nil : (.label, event.event == "labeled" ? "added the \(noun) \(list(names))" : "removed the \(noun) \(list(names))")
            case "assigned", "unassigned":
                let people = group.compactMap { $0.assignee?.login }
                described = people.isEmpty ? nil : (.assignment, event.event == "assigned" ? "assigned \(list(people))" : "unassigned \(list(people))")
            case "renamed":
                described = event.rename.map { (.renamed, "changed the title from \"\($0.from)\" to \"\($0.to)\"") }
            case "head_ref_force_pushed": described = (.forcePush, "force-pushed the branch")
            case "closed":
                // A merge closes the pull request as well; one line about it is enough.
                described = merges.contains { abs($0.timeIntervalSince(event.createdAt)) < 5 } ? nil : (.closed, "closed this pull request")
            case "reopened": described = (.reopened, "reopened this pull request")
            case "merged": described = (.merged, "merged this pull request")
            case "ready_for_review": described = (.draft, "marked this pull request as ready for review")
            case "convert_to_draft": described = (.draft, "marked this pull request as a draft")
            case "head_ref_deleted": described = (.branch, "deleted the branch")
            case "head_ref_restored": described = (.branch, "restored the branch")
            case "base_ref_changed": described = (.branch, "changed the base branch")
            case "review_dismissed": described = (.dismissal, "dismissed a review")
            default: described = nil
            }
            return described.map { TimelineEvent(id: "event-\(event.id)", kind: $0.0, actor: event.actor, text: $0.1, date: event.createdAt) }
        }
    }

    /// Comments and reviews in the order they happened.
    /// A review that only comments and has no summary is left out, unless it started a thread
    /// (`withThreads`): then it is where that thread is shown.
    public static func merge(comments: [IssueComment], reviews: [Review], withThreads: Set<Int> = []) -> [TimelineEntry] {
        let fromComments = comments.map {
            TimelineEntry(id: "comment-\($0.id)", kind: .comment, author: $0.user, body: $0.body ?? "", date: $0.createdAt, htmlUrl: $0.htmlUrl,
                          commentID: .conversation($0.id))
        }
        let fromReviews = reviews.compactMap { review -> TimelineEntry? in
            // A pending review is a draft only its author sees.
            guard let date = review.submittedAt else { return nil }
            let body = review.body ?? ""
            let kind: TimelineEntry.Kind
            switch review.state {
            case "APPROVED": kind = .approved
            case "CHANGES_REQUESTED": kind = .changesRequested
            case "DISMISSED": kind = .dismissed
            case "COMMENTED":
                // Without a summary and without a thread of its own this review is only a reply in a thread.
                guard !body.isEmpty || withThreads.contains(review.id) else { return nil }
                kind = .reviewed
            default: return nil
            }
            return TimelineEntry(id: "review-\(review.id)", kind: kind, author: review.user, body: body, date: date, htmlUrl: review.htmlUrl,
                                 commentID: .review(review.id))
        }
        return (fromComments + fromReviews).sorted { $0.date < $1.date }
    }
}

/// Everything the pull request screen shows.
@MainActor
@Observable
public final class PullRequestStore {
    public let ref: PullRequestRef
    public private(set) var pullRequest: Loadable<PullRequest> = .idle
    public private(set) var timeline: Loadable<[TimelineItem]> = .idle
    /// True when the conversation is longer than what was loaded, so its newest part is missing.
    public private(set) var timelineIsCut = false
    public private(set) var commits: Loadable<[CommitSummary]> = .idle
    /// The checks of the head commit: GitHub Actions jobs and commit statuses.
    public private(set) var checks: Loadable<[Check]> = .idle
    /// Nil until loaded; the merge form then offers every method and GitHub decides.
    public private(set) var mergeSettings: MergeSettings?
    public private(set) var reviewerCandidates: Loadable<[Owner]> = .idle
    /// What the side of the screen shows besides reviewers, checks and merge. Loaded and changed in
    /// `PullRequestDetailsStore.swift`.
    public internal(set) var details: Loadable<PullRequestDetails> = .idle
    /// The projects the pull request is in. Apart from the details, because a token may not be allowed to read them.
    public internal(set) var projects: Loadable<[String]> = .idle
    /// The labels and the open milestones of the repository, loaded when their picker is first opened.
    public internal(set) var repositoryLabels: Loadable<[IssueLabel]> = .idle
    public internal(set) var milestones: Loadable<[Milestone]> = .idle
    /// Where Copilot stands as a reviewer here.
    public private(set) var copilot: Loadable<CopilotReview> = .idle
    /// Repositories where GitHub refused a Copilot review for the repository itself. Kept while the app runs.
    private static var withoutCopilot: Set<String> = []
    /// True once the head branch was deleted from here, so the button is not offered twice.
    public private(set) var branchDeleted = false
    public let sender = ChangeSender()

    let client: GitHubClient
    /// What the conversation was last built from, kept to build it again when the threads are known.
    @ObservationIgnored private var conversation: (comments: [IssueComment], reviews: [Review], commits: [CommitSummary], events: [TimelineEvent])?

    /// The login of the account that is looking: left out of the people a comment can mention, and the one
    /// whose own texts can be changed.
    private let viewer: String?

    public init(ref: PullRequestRef, viewer: String? = nil, client: GitHubClient) {
        self.ref = ref
        self.viewer = viewer
        self.client = client
    }

    public func load() async {
        if pullRequest.value == nil { pullRequest = .loading }
        do {
            pullRequest = .loaded(try await client.pullRequest(ref))
        } catch {
            pullRequest = .failed(error)
            return
        }
        async let timelineLoad: Void = loadTimeline()
        async let checksLoad: Void = loadChecks()
        async let copilotLoad: Void = loadCopilot()
        _ = await (timelineLoad, checksLoad, copilotLoad)
    }

    /// Fails on its own: the pull request is read and reviewed the same without it.
    public func loadCopilot() async {
        do {
            copilot = .loaded(try await client.copilotReview(of: ref))
        } catch {
            copilot = .failed(error)
        }
    }

    /// True when Copilot can be asked here: the repository allows an effort, and GitHub has not said,
    /// since the app started, that this repository gets no Copilot reviews.
    public var offersCopilot: Bool {
        copilot.value?.efforts.isEmpty == false && !Self.withoutCopilot.contains(ref.repository)
    }

    /// The last review Copilot wrote, as an item of the conversation.
    public var lastCopilotReview: String? {
        (timeline.value ?? []).reversed().lazy.compactMap { item -> String? in
            guard case .entry(let entry) = item, entry.reviewID != nil, entry.author?.login == CopilotReview.login else { return nil }
            return entry.id
        }.first
    }

    /// Asks Copilot for a review. GitHub spends the Copilot quota of the person on it.
    public func requestCopilotReview(effort: CopilotEffort) async {
        guard let id = pullRequest.value?.nodeId else { return }
        _ = await sender.run { try await self.client.requestCopilotReview(pullRequestID: id, effort: effort) }
        if (sender.error as? CopilotReviewRefusal)?.isForRepository == true { Self.withoutCopilot.insert(ref.repository) }
        // The conversation as well: GitHub adds "requested a review from Copilot" to it.
        async let stand: Void = loadCopilot()
        async let conversation: Void = loadTimeline()
        _ = await (stand, conversation)
    }

    /// Called every few seconds while the screen is open. Does nothing unless Copilot is asked for a review;
    /// once the review came, the conversation is read again. True then, so the threads can be read again too.
    public func refreshAwaitedCopilot() async -> Bool {
        guard copilot.value?.isRequested == true else { return false }
        await loadCopilot()
        guard copilot.value?.isRequested == false else { return false }
        await loadTimeline()
        return true
    }

    public func loadTimeline() async {
        if timeline.value == nil { timeline = .loading }
        do {
            async let comments = client.issueComments(of: ref)
            async let reviews = client.reviews(of: ref)
            async let pushed = client.commits(of: ref)
            async let happened = client.events(of: ref)
            let (commentPage, reviewPage, commitPage, eventPage) = try await (comments, reviews, pushed, happened)
            commits = .loaded(commitPage.items)
            timelineIsCut = commentPage.hasNext || reviewPage.hasNext || commitPage.hasNext || eventPage.hasNext
            conversation = (commentPage.items, reviewPage.items, commitPage.items, Timeline.events(eventPage.items))
            buildTimeline()
        } catch {
            timeline = .failed(error)
        }
    }

    /// The reviews that started a thread on a line. The threads are loaded by the review store; told here,
    /// because a review without a summary is in the conversation only for its threads.
    public var reviewsWithThreads: Set<Int> = [] {
        didSet { if reviewsWithThreads != oldValue { buildTimeline() } }
    }

    private func buildTimeline() {
        guard let conversation else { return }
        let entries = Timeline.merge(comments: conversation.comments, reviews: conversation.reviews, withThreads: reviewsWithThreads)
        timeline = .loaded(Timeline.items(entries: entries, commits: conversation.commits, events: conversation.events))
    }

    /// The checks of the commit that is on screen. A token may be allowed to read the pull request
    /// and not its checks, so this fails on its own and the rest of the page stays.
    public func loadChecks() async {
        guard let sha = pullRequest.value?.head.sha else { return }
        if checks.value == nil { checks = .loading }
        do {
            checks = .loaded(try await client.checks(of: ref.repository, sha: sha))
        } catch {
            checks = .failed(error)
        }
    }

    /// Who a comment here can mention: the author, the reviewers and everyone who wrote in the
    /// conversation, then the people of the repository once they are loaded.
    public var mentionPeople: [Owner] {
        var inPullRequest: [Owner] = []
        if let pullRequest = pullRequest.value {
            if let author = pullRequest.user { inPullRequest.append(author) }
            inPullRequest += pullRequest.requestedReviewers ?? []
        }
        for case .entry(let entry) in timeline.value ?? [] {
            if let author = entry.author { inPullRequest.append(author) }
        }
        return Mention.people(inPullRequest: inPullRequest, inRepository: reviewerCandidates.value ?? [], except: viewer)
    }

    /// Who approved and who asked for changes, from the loaded conversation.
    public var verdicts: [ReviewVerdict] {
        Timeline.verdicts(in: timeline.value ?? [])
    }

    public var hasRunningChecks: Bool {
        checks.value?.contains { $0.state == .pending } == true
    }

    /// Called every few seconds while the screen is open. Does nothing unless a check is running;
    /// when the last one finishes, the pull request is fetched again, because whether it can be merged depends on them.
    public func refreshRunningChecks() async {
        guard hasRunningChecks else { return }
        await loadChecks()
        if !hasRunningChecks { await load() }
    }

    public func loadCommits() async {
        guard commits.value == nil, !commits.isLoading else { return }
        commits = .loading
        do {
            commits = .loaded(try await client.commits(of: ref).items)
        } catch {
            commits = .failed(error)
        }
    }

    // MARK: Actions

    /// The head branch can be deleted from here: the pull request is merged and the branch is in the same repository.
    public var deletableBranch: String? {
        guard let pullRequest = pullRequest.value, pullRequest.status == .merged, !branchDeleted,
              pullRequest.head.repo?.fullName == ref.repository, mergeSettings?.deleteBranchOnMerge != true else { return nil }
        return pullRequest.head.ref
    }

    public func loadMergeSettings() async {
        guard mergeSettings == nil else { return }
        // Losing this error is right: the settings only narrow the choice, and GitHub checks the method anyway.
        mergeSettings = try? await client.mergeSettings(of: ref.repository)
    }

    /// Adds a comment to the conversation. False when the text is empty or GitHub refused; the reason is in `sender`.
    public func comment(_ text: String) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        guard await sender.run({ try await self.client.comment(on: self.ref, body: body) }) != nil else { return false }
        await loadTimeline()
        return true
    }

    /// Whether the account that is looking wrote it. Only an own text can be changed or deleted here, also where
    /// GitHub would let a maintainer change the text of somebody else.
    public func isOwn(_ author: Owner?) -> Bool {
        guard let viewer, let author else { return false }
        return author.login.lowercased() == viewer.lowercased()
    }

    /// Replaces the text of a comment or the summary of a review. Returns true when GitHub accepted it.
    public func edit(_ id: CommentID, text: String) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        guard await sender.run({ try await self.client.editComment(id, in: self.ref, body: body) }) != nil else { return false }
        await loadTimeline()
        return true
    }

    public func delete(_ id: CommentID) async {
        guard await sender.run({ try await self.client.deleteComment(id, in: self.ref) }) != nil else { return }
        await loadTimeline()
    }

    public func editDescription(_ text: String) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        guard let updated = await sender.run({ try await self.client.setDescription(body, of: self.ref) }) else { return false }
        pullRequest = .loaded(updated)
        return true
    }

    public func setOpen(_ open: Bool) async {
        if let updated = await sender.run({ try await self.client.setOpen(open, pullRequest: self.ref) }) {
            pullRequest = .loaded(updated)
            await load()
        }
    }

    /// Makes the pull request a draft, or ready for review. Nothing happens while GitHub did not say its node id.
    public func setDraft(_ draft: Bool) async {
        guard let id = pullRequest.value?.nodeId else { return }
        if await sender.run({ try await self.client.setDraft(draft, pullRequestID: id) }) != nil {
            await load()
        }
    }

    /// Merges the commit that is on screen. Returns true when GitHub merged it.
    public func merge(method: MergeMethod) async -> Bool {
        guard let sha = pullRequest.value?.head.sha else { return false }
        guard await sender.run({ try await self.client.merge(self.ref, method: method, sha: sha) }) != nil else { return false }
        await load()
        return true
    }

    public func deleteBranch() async {
        guard let branch = deletableBranch else { return }
        if await sender.run({ try await self.client.deleteBranch(branch, in: self.ref.repository) }) != nil {
            branchDeleted = true
        }
    }

    public func loadReviewerCandidates() async {
        guard reviewerCandidates.value == nil, !reviewerCandidates.isLoading else { return }
        reviewerCandidates = .loading
        do {
            reviewerCandidates = .loaded(try await client.reviewerCandidates(in: ref.repository, page: 1).items)
        } catch {
            reviewerCandidates = .failed(error)
        }
    }

    public func setReviewRequested(_ requested: Bool, login: String) async {
        let name = login.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if await sender.run({ try await self.client.setReviewRequested(requested, logins: [name], for: self.ref) }) != nil {
            await load()
        }
    }
}

public enum PullRequestRules {
    /// Why a pull request cannot be created yet, or nil when it can.
    public static func createProblem(title: String, head: String?, base: String?, sameRepository: Bool) -> String? {
        guard let head, let base else { return "Choose the branch with the changes and the branch they go into." }
        // Across a fork the same name is normal: "main" of the fork into "main" of the original.
        if sameRepository, head == base { return "The two branches are the same; there is nothing to merge." }
        if title.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the pull request a title." }
        return nil
    }

    /// The repositories a pull request can go between, the original first: the original, the repository on
    /// screen when it is a fork, and the user's own fork.
    public static func candidates(current: RepositoryFamily, viewerFork: RepositoryFamily?) -> [Repository] {
        let root = current.parent ?? current.repository
        var result = [root]
        if current.repository.id != root.id { result.append(current.repository) }
        // Only a fork of this very repository counts; a repository that merely shares the name does not.
        if let fork = viewerFork, fork.parent?.id == root.id, !result.contains(where: { $0.id == fork.repository.id }) {
            result.append(fork.repository)
        }
        return result
    }

    /// What GitHub wants as `head`: the bare branch inside one repository, "owner:branch" from a fork.
    public static func head(branch: String, source: Repository, target: Repository) -> String {
        source.id == target.id ? branch : "\(source.owner.login):\(branch)"
    }
}

/// The form for a new pull request: inside one repository, or from a fork into the original.
@MainActor
@Observable
public final class NewPullRequestStore {
    /// The repository the form was opened from.
    public let repository: Repository
    /// The repositories to choose from, the original first.
    public private(set) var repositories: Loadable<[Repository]> = .idle
    public private(set) var source: Repository
    public private(set) var target: Repository
    public private(set) var sourceBranches: Loadable<[String]> = .idle
    public private(set) var targetBranches: Loadable<[String]> = .idle
    public var head: String?
    public var base: String?
    public var title = ""
    public var body = ""
    public var draft = false
    public let sender = ChangeSender()

    private let client: GitHubClient
    private let viewer: String?

    /// `viewer` is the login of the account in use; its fork of the repository is offered as a source.
    public init(repository: Repository, viewer: String?, client: GitHubClient) {
        self.repository = repository
        self.viewer = viewer
        self.client = client
        source = repository
        target = repository
        base = repository.defaultBranch
    }

    public var problem: String? {
        PullRequestRules.createProblem(title: title, head: head, base: base, sameRepository: source.id == target.id)
    }

    /// Finds the original and the forks, then loads the branches. Changes go from a fork into the original by default.
    public func load() async {
        repositories = .loading
        do {
            let current = try await client.repositoryFamily(of: repository.fullName)
            let root = current.parent ?? current.repository
            var viewerFork: RepositoryFamily?
            if let viewer, viewer != root.owner.login, viewer != repository.owner.login {
                // Losing this error is right: most people have no fork, and a 404 here means exactly that.
                viewerFork = try? await client.repositoryFamily(of: "\(viewer)/\(root.name)")
            }
            let all = PullRequestRules.candidates(current: current, viewerFork: viewerFork)
            repositories = .loaded(all)
            target = root
            source = all.first { $0.id != root.id } ?? root
            base = root.defaultBranch
            head = nil
        } catch {
            repositories = .failed(error)
            return
        }
        async let sourceLoad: Void = loadSourceBranches()
        async let targetLoad: Void = loadTargetBranches()
        _ = await (sourceLoad, targetLoad)
    }

    public func select(source repository: Repository) async {
        guard repository.id != source.id else { return }
        source = repository
        head = nil
        await loadSourceBranches()
    }

    public func select(target repository: Repository) async {
        guard repository.id != target.id else { return }
        target = repository
        base = repository.defaultBranch
        await loadTargetBranches()
    }

    private func loadSourceBranches() async {
        let repository = source
        sourceBranches = .loading
        let result = await branchNames(of: repository)
        if repository.id == source.id { sourceBranches = result }
    }

    private func loadTargetBranches() async {
        let repository = target
        targetBranches = .loading
        let result = await branchNames(of: repository)
        if repository.id == target.id { targetBranches = result }
    }

    /// The first 100 branches; a repository with more needs the pull request opened on GitHub.
    private func branchNames(of repository: Repository) async -> Loadable<[String]> {
        do {
            return .loaded(try await client.branches(of: repository, page: 1).items.map(\.name))
        } catch {
            return .failed(error)
        }
    }

    /// Creates the pull request in the target repository and returns where it is, or nil when GitHub refused.
    public func create() async -> PullRequestRef? {
        guard problem == nil, let head, let base else { return nil }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = NewPullRequest(title: title.trimmingCharacters(in: .whitespaces),
                                 head: PullRequestRules.head(branch: head, source: source, target: target), base: base,
                                 body: text.isEmpty ? nil : text, draft: draft)
        let target = target
        let created = await sender.run { try await self.client.createPullRequest(new, in: target.fullName) }
        return created.map { PullRequestRef(repository: target.fullName, number: $0.number) }
    }
}
