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
}

public enum Timeline {
    /// Comments and reviews in the order they happened.
    public static func merge(comments: [IssueComment], reviews: [Review]) -> [TimelineEntry] {
        let fromComments = comments.map {
            TimelineEntry(id: "comment-\($0.id)", kind: .comment, author: $0.user, body: $0.body ?? "", date: $0.createdAt, htmlUrl: $0.htmlUrl)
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
                // Without a summary this review only carries inline comments, which belong to the diff.
                guard !body.isEmpty else { return nil }
                kind = .reviewed
            default: return nil
            }
            return TimelineEntry(id: "review-\(review.id)", kind: kind, author: review.user, body: body, date: date, htmlUrl: review.htmlUrl)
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
    public private(set) var timeline: Loadable<[TimelineEntry]> = .idle
    public private(set) var commits: Loadable<[CommitSummary]> = .idle
    /// Nil until loaded; the merge form then offers every method and GitHub decides.
    public private(set) var mergeSettings: MergeSettings?
    public private(set) var reviewerCandidates: Loadable<[Owner]> = .idle
    /// True once the head branch was deleted from here, so the button is not offered twice.
    public private(set) var branchDeleted = false
    public let sender = ChangeSender()

    private let client: GitHubClient

    public init(ref: PullRequestRef, client: GitHubClient) {
        self.ref = ref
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
        await loadTimeline()
    }

    public func loadTimeline() async {
        if timeline.value == nil { timeline = .loading }
        do {
            async let comments = client.issueComments(of: ref, page: 1)
            async let reviews = client.reviews(of: ref, page: 1)
            timeline = .loaded(Timeline.merge(comments: try await comments.items, reviews: try await reviews.items))
        } catch {
            timeline = .failed(error)
        }
    }

    public func loadCommits() async {
        guard commits.value == nil, !commits.isLoading else { return }
        commits = .loading
        do {
            commits = .loaded(try await client.commits(of: ref, page: 1).items)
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

    public func setOpen(_ open: Bool) async {
        if let updated = await sender.run({ try await self.client.setOpen(open, pullRequest: self.ref) }) {
            pullRequest = .loaded(updated)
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
    public static func createProblem(title: String, head: String?, base: String?) -> String? {
        guard let head, let base else { return "Choose the branch with the changes and the branch they go into." }
        if head == base { return "The two branches are the same; there is nothing to merge." }
        if title.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the pull request a title." }
        return nil
    }
}

/// The form for a new pull request in one repository.
@MainActor
@Observable
public final class NewPullRequestStore {
    public let repository: Repository
    public private(set) var branches: Loadable<[String]> = .idle
    public var base: String?
    public var head: String?
    public var title = ""
    public var body = ""
    public var draft = false
    public let sender = ChangeSender()

    private let client: GitHubClient

    public init(repository: Repository, client: GitHubClient) {
        self.repository = repository
        self.client = client
        base = repository.defaultBranch
    }

    public var problem: String? {
        PullRequestRules.createProblem(title: title, head: head, base: base)
    }

    /// The first 100 branches; a repository with more needs the name typed on GitHub.
    public func loadBranches() async {
        branches = .loading
        do {
            branches = .loaded(try await client.branches(of: repository, page: 1).items.map(\.name))
        } catch {
            branches = .failed(error)
        }
    }

    /// Creates the pull request and returns where it is, or nil when GitHub refused.
    public func create() async -> PullRequestRef? {
        guard problem == nil, let head, let base else { return nil }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = NewPullRequest(title: title.trimmingCharacters(in: .whitespaces), head: head, base: base,
                                 body: text.isEmpty ? nil : text, draft: draft)
        let created = await sender.run { try await self.client.createPullRequest(new, in: self.repository.fullName) }
        return created.map { PullRequestRef(repository: repository.fullName, number: $0.number) }
    }
}
