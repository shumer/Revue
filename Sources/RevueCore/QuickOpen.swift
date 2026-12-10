import Foundation
import GitHubAPI
import Observation

/// Where the quick open panel can take the user.
public enum QuickOpenTarget: Hashable, Identifiable, Sendable {
    case repository(Repository)
    case pullRequest(PullRequestRef)

    public var id: String {
        switch self {
        case .repository(let repository): "repository-\(repository.id)"
        case .pullRequest(let ref): "pull-\(ref.repository)#\(ref.number)"
        }
    }
}

public enum QuickOpen {
    /// The most repositories listed at once: what fits in the panel without scrolling far.
    public static let limit = 12

    /// A pull request named by the text: "#12" in the repository on screen, "owner/name#12",
    /// or the address of its page on GitHub.
    public static func pullRequest(in text: String, repository current: String?) -> PullRequestRef? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: text), url.scheme == "https" || url.scheme == "http" {
            // "/owner/name/pull/12", possibly with "/files" after it.
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 4, parts[2] == "pull", let number = positive(parts[3]) else { return nil }
            return PullRequestRef(repository: "\(parts[0])/\(parts[1])", number: number)
        }
        let pieces = text.split(separator: "#", omittingEmptySubsequences: false)
        guard pieces.count == 2, let number = positive(String(pieces[1])) else { return nil }
        let name = String(pieces[0])
        if name.isEmpty { return current.map { PullRequestRef(repository: $0, number: number) } }
        let path = name.split(separator: "/", omittingEmptySubsequences: false)
        guard path.count == 2, path.allSatisfy({ !$0.isEmpty && !$0.contains(" ") }) else { return nil }
        return PullRequestRef(repository: name, number: number)
    }

    /// The known repositories whose "owner/name" contains every word of the text, in the order given,
    /// without repeats. An empty text keeps them all.
    public static func repositories(matching text: String, in known: [Repository]) -> [Repository] {
        let words = text.lowercased().split(separator: " ")
        var seen = Set<Int>()
        return known.filter { repository in
            let name = repository.fullName.lowercased()
            return words.allSatisfy { name.contains($0) } && seen.insert(repository.id).inserted
        }
    }

    private static func positive(_ text: String) -> Int? {
        guard text.allSatisfy(\.isNumber), let number = Int(text), number > 0 else { return nil }
        return number
    }
}

/// The quick open panel: what is already on this Mac answers at once, GitHub answers a moment later.
@MainActor
@Observable
public final class QuickOpenStore {
    public private(set) var targets: [QuickOpenTarget] = []
    public private(set) var isSearching = false
    /// The search on GitHub failed. What is known locally is still listed.
    public private(set) var error: (any Error)?

    private let known: [Repository]
    private let scopes: [RepositoryScope]
    private let currentRepository: String?
    private let client: GitHubClient
    private let delay: Duration

    /// `known` are the repositories of the sidebar, `scopes` the owners GitHub is searched in, and
    /// `currentRepository` is what "#12" refers to.
    public init(known: [Repository], scopes: [RepositoryScope], currentRepository: String?, client: GitHubClient,
                delay: Duration = .milliseconds(300)) {
        self.known = known
        self.scopes = scopes
        self.currentRepository = currentRepository
        self.client = client
        self.delay = delay
        targets = Self.local(text: "", known: known, currentRepository: currentRepository)
    }

    /// Called for every change of the text, in a task that is cancelled by the next change. That
    /// cancellation is the debounce: GitHub is asked only for a text that stayed for `delay`.
    public func update(text: String) async {
        let local = Self.local(text: text, known: known, currentRepository: currentRepository)
        targets = local
        error = nil
        let name = text.trimmingCharacters(in: .whitespaces)
        // A pull request reference and a text too short to search are answered locally.
        guard name.count >= 2, QuickOpen.pullRequest(in: text, repository: currentRepository) == nil, !scopes.isEmpty else {
            isSearching = false
            return
        }
        isSearching = true
        defer { if !Task.isCancelled { isSearching = false } }
        do {
            try await Task.sleep(for: delay)
            let found = try await client.searchRepositories(in: scopes, name: name, page: 1, perPage: QuickOpen.limit).items
            guard !Task.isCancelled else { return }
            let listed = Set(local.map(\.id))
            let added = found.map(QuickOpenTarget.repository).filter { !listed.contains($0.id) }
            targets = Array((local + added).prefix(QuickOpen.limit))
        } catch is CancellationError {
            // The text changed; the next call takes over.
        } catch {
            if !Task.isCancelled { self.error = error }
        }
    }

    private static func local(text: String, known: [Repository], currentRepository: String?) -> [QuickOpenTarget] {
        if let ref = QuickOpen.pullRequest(in: text, repository: currentRepository) { return [.pullRequest(ref)] }
        return QuickOpen.repositories(matching: text, in: known).prefix(QuickOpen.limit).map(QuickOpenTarget.repository)
    }
}
