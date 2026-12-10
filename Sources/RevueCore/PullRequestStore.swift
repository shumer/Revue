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
