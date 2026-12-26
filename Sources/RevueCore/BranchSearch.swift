import Foundation
import GitHubAPI
import Observation

/// The branches a branch picker offers: the first ones of a repository, or the ones GitHub finds for
/// the typed text.
@MainActor
@Observable
public final class BranchSearch {
    public private(set) var names: Loadable<[String]> = .idle

    private let client: GitHubClient
    private let delay: Duration

    public init(client: GitHubClient, delay: Duration = .milliseconds(350)) {
        self.client = client
        self.delay = delay
    }

    /// Called for every change of the text, in a task that is cancelled by the next change. That
    /// cancellation is the debounce: GitHub is asked only for a text that stayed for `delay`.
    public func update(repository: Repository, text: String) async {
        let typed = text.trimmingCharacters(in: .whitespaces)
        // The list found before stays while the next one is on its way, so the rows do not blink.
        if names.value == nil { names = .loading }
        do {
            if !typed.isEmpty { try await Task.sleep(for: delay) }
            let found = try await client.searchBranches(of: repository, matching: typed)
            if !Task.isCancelled { names = .loaded(found) }
        } catch is CancellationError {
            // The text changed; the next call takes over.
        } catch {
            if !Task.isCancelled { names = .failed(error) }
        }
    }
}
