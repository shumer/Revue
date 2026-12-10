import GitHubAPI
import Observation

/// One commit and the diffs of the files it changed.
@MainActor
@Observable
public final class CommitStore {
    /// GitHub sends at most this many files with a commit.
    public static let fileLimit = 300

    public let ref: CommitRef
    public private(set) var commit: Loadable<CommitDetail> = .idle
    public private(set) var files: [ReviewFile] = []
    /// True when the commit likely changes more files than GitHub sent.
    public var filesTruncated: Bool { files.count >= Self.fileLimit }

    private let client: GitHubClient

    public init(ref: CommitRef, client: GitHubClient) {
        self.ref = ref
        self.client = client
    }

    public func load() async {
        if commit.value == nil { commit = .loading }
        do {
            let detail = try await client.commit(ref)
            files = (detail.files ?? []).map(ReviewFile.init)
            commit = .loaded(detail)
        } catch {
            commit = .failed(error)
        }
    }
}
