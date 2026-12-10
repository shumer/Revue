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
}
