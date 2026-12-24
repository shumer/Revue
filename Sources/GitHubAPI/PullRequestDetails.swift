import Foundation

/// A milestone of a repository.
public struct Milestone: Decodable, Hashable, Identifiable, Sendable {
    public let number: Int
    public let title: String

    public var id: Int { number }

    public init(number: Int, title: String) {
        self.number = number
        self.title = title
    }
}

/// An issue that merging the pull request closes.
public struct LinkedIssue: Decodable, Hashable, Identifiable, Sendable {
    public let number: Int
    public let title: String
    public let url: URL
    /// OPEN or CLOSED.
    public let state: String

    public var id: URL { url }
}

/// What the side of a pull request shows besides its reviewers, checks and merge.
public struct PullRequestDetails: Equatable, Sendable {
    public let assignees: [Owner]
    public let labels: [IssueLabel]
    public let milestone: Milestone?
    public let participants: [Owner]
    public let closingIssues: [LinkedIssue]
    /// The user gets notifications about this pull request.
    public let isSubscribed: Bool
    public let canSubscribe: Bool
    /// Only people with write access can comment.
    public let isLocked: Bool
    /// The pull request comes from a fork, where its author decides whether maintainers may push to it.
    public let isFromFork: Bool
    public let isOwn: Bool
    public let maintainerCanModify: Bool

    public init(assignees: [Owner] = [], labels: [IssueLabel] = [], milestone: Milestone? = nil, participants: [Owner] = [],
                closingIssues: [LinkedIssue] = [], isSubscribed: Bool = false, canSubscribe: Bool = false, isLocked: Bool = false,
                isFromFork: Bool = false, isOwn: Bool = false, maintainerCanModify: Bool = false) {
        self.assignees = assignees
        self.labels = labels
        self.milestone = milestone
        self.participants = participants
        self.closingIssues = closingIssues
        self.isSubscribed = isSubscribed
        self.canSubscribe = canSubscribe
        self.isLocked = isLocked
        self.isFromFork = isFromFork
        self.isOwn = isOwn
        self.maintainerCanModify = maintainerCanModify
    }

    /// The names to send to GitHub so that `label` is set or not; the rest stay as they are.
    public func labelNames(setting label: String, to isSet: Bool) -> [String] {
        let others = labels.map(\.name).filter { $0 != label }
        return isSet ? others + [label] : others
    }
}

extension GitHubClient {
    private struct PullRequestVariables: Encodable {
        let owner: String
        let name: String
        let number: Int
    }

    private struct Nodes<Node: Decodable & Sendable>: Decodable, Sendable {
        let nodes: [Node]
    }

    /// Everything the side of a pull request shows, in one request. GraphQL, because REST has no
    /// participants, no subscription and no issues the pull request closes.
    public func details(of ref: PullRequestRef) async throws -> PullRequestDetails {
        struct Result: Decodable {
            struct Repository: Decodable {
                struct PullRequest: Decodable {
                    let locked: Bool
                    let maintainerCanModify: Bool
                    let isCrossRepository: Bool
                    let viewerDidAuthor: Bool
                    let viewerCanSubscribe: Bool
                    let viewerSubscription: String?
                    let milestone: Milestone?
                    let assignees: Nodes<Owner>
                    let labels: Nodes<IssueLabel>?
                    let participants: Nodes<Owner>
                    let closingIssuesReferences: Nodes<LinkedIssue>?
                }
                let pullRequest: PullRequest?
            }
            let repository: Repository?
        }
        let (owner, name) = try Self.ownerAndName(ref.repository)
        let query = """
            query($owner: String!, $name: String!, $number: Int!) {
              repository(owner: $owner, name: $name) { pullRequest(number: $number) {
                locked maintainerCanModify isCrossRepository viewerDidAuthor viewerCanSubscribe viewerSubscription
                milestone { number title }
                assignees(first: 50) { nodes { login avatarUrl } }
                labels(first: 100) { nodes { name color } }
                participants(first: 50) { nodes { login avatarUrl } }
                closingIssuesReferences(first: 50) { nodes { number title url state } }
              } }
            }
            """
        let result: Result = try await graphQL(query, variables: PullRequestVariables(owner: owner, name: name, number: ref.number))
        // A repository the token cannot see comes back as null, not as an error.
        guard let found = result.repository?.pullRequest else { throw GitHubError.http(status: 404, message: nil) }
        return PullRequestDetails(assignees: found.assignees.nodes, labels: found.labels?.nodes ?? [], milestone: found.milestone,
                                  participants: found.participants.nodes, closingIssues: found.closingIssuesReferences?.nodes ?? [],
                                  isSubscribed: found.viewerSubscription == "SUBSCRIBED", canSubscribe: found.viewerCanSubscribe,
                                  isLocked: found.locked, isFromFork: found.isCrossRepository, isOwn: found.viewerDidAuthor,
                                  maintainerCanModify: found.maintainerCanModify)
    }

    /// The titles of the projects a pull request is in. A classic token needs the `read:project` scope
    /// for it, which is why this is asked apart from the rest: it fails on its own.
    public func projects(of ref: PullRequestRef) async throws -> [String] {
        struct Result: Decodable {
            struct Repository: Decodable {
                struct PullRequest: Decodable {
                    struct Item: Decodable, Sendable {
                        struct Project: Decodable, Sendable { let title: String }
                        let project: Project?
                    }
                    let projectItems: Nodes<Item>
                }
                let pullRequest: PullRequest?
            }
            let repository: Repository?
        }
        let (owner, name) = try Self.ownerAndName(ref.repository)
        let query = """
            query($owner: String!, $name: String!, $number: Int!) {
              repository(owner: $owner, name: $name) { pullRequest(number: $number) {
                projectItems(first: 20) { nodes { project { title } } }
              } }
            }
            """
        let result: Result = try await graphQL(query, variables: PullRequestVariables(owner: owner, name: name, number: ref.number))
        guard let found = result.repository?.pullRequest else { throw GitHubError.http(status: 404, message: nil) }
        return found.projectItems.nodes.compactMap { $0.project?.title }
    }

    /// The labels of a repository, 100 a page.
    public func labels(in repository: String, page: Int) async throws -> Page<IssueLabel> {
        try await list("repos/\(repository)/labels", page: page)
    }

    /// The open milestones of a repository, 100 a page.
    public func milestones(in repository: String, page: Int) async throws -> Page<Milestone> {
        try await list("repos/\(repository)/milestones", page: page)
    }

    /// Assigns people to a pull request, or takes them off it. GitHub notifies them.
    public func setAssigned(_ assigned: Bool, logins: [String], to ref: PullRequestRef) async throws {
        struct Payload: Encodable { let assignees: [String] }
        try await send(assigned ? .post : .delete, "repos/\(ref.repository)/issues/\(ref.number)/assignees", body: Payload(assignees: logins))
    }

    /// Replaces the labels of a pull request with these.
    public func setLabels(_ names: [String], of ref: PullRequestRef) async throws {
        struct Payload: Encodable { let labels: [String] }
        try await send(.put, "repos/\(ref.repository)/issues/\(ref.number)/labels", body: Payload(labels: names))
    }

    /// Puts a pull request into a milestone, or out of any with nil.
    public func setMilestone(_ number: Int?, of ref: PullRequestRef) async throws {
        struct Payload: Encodable {
            let milestone: Int?

            // Written by hand: "no milestone" has to be sent as null, and a nil is left out otherwise.
            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(milestone, forKey: .milestone)
            }

            private enum CodingKeys: String, CodingKey { case milestone }
        }
        try await send(.patch, "repos/\(ref.repository)/issues/\(ref.number)", body: Payload(milestone: number))
    }

    /// Locks the conversation of a pull request, so only people with write access can comment, or unlocks it.
    public func setLocked(_ locked: Bool, _ ref: PullRequestRef) async throws {
        struct Nothing: Encodable {}
        let path = "repos/\(ref.repository)/issues/\(ref.number)/lock"
        if locked {
            try await send(.put, path, body: Nothing())
        } else {
            try await delete(path)
        }
    }

    /// Lets the maintainers of the repository push to the branch of a pull request from a fork, or not.
    public func setMaintainerCanModify(_ allowed: Bool, _ ref: PullRequestRef) async throws {
        struct Payload: Encodable { let maintainerCanModify: Bool }
        try await send(.patch, "repos/\(ref.repository)/pulls/\(ref.number)", body: Payload(maintainerCanModify: allowed))
    }

    /// Turns notifications about a pull request on or off for the user. `id` is the node id of the pull request.
    public func setSubscribed(_ subscribed: Bool, pullRequestID id: String) async throws {
        struct Variables: Encodable {
            let id: String
            let state: String
        }
        struct Result: Decodable {
            struct Change: Decodable {
                struct Subscribable: Decodable { let viewerSubscription: String? }
                let subscribable: Subscribable?
            }
            let change: Change?
        }
        let query = """
            mutation($id: ID!, $state: SubscriptionState!) {
              change: updateSubscription(input: {subscribableId: $id, state: $state}) { subscribable { viewerSubscription } }
            }
            """
        let result: Result = try await graphQL(query, variables: Variables(id: id, state: subscribed ? "SUBSCRIBED" : "UNSUBSCRIBED"))
        guard result.change?.subscribable != nil else { throw GitHubError.invalidResponse }
    }
}
