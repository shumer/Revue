import Foundation
import GitHubAPI
import Observation

/// Everything the "Code" tab of one repository shows, and the branch the other tabs follow.
@MainActor
@Observable
public final class RepositoryBrowser {
    public struct Tree: Sendable {
        public let nodes: [FileNode]
        public let isTruncated: Bool
    }

    public let repository: Repository
    public private(set) var ref: String
    public private(set) var branches: [Branch] = []
    public private(set) var tree: Loadable<Tree> = .idle
    public private(set) var selectedPath: String?
    public private(set) var file: Loadable<FileContent> = .idle
    /// Blame of the open file. Loaded when the blame view asks for it.
    public private(set) var blame: Loadable<[BlameLine]> = .idle

    private let client: GitHubClient

    public init(repository: Repository, client: GitHubClient) {
        self.repository = repository
        self.client = client
        ref = repository.defaultBranch
    }

    /// Loads the tree of the current ref and opens the README when nothing is selected.
    public func loadTree() async {
        let ref = ref
        tree = .loading
        do {
            let result = try await client.tree(of: repository, ref: ref)
            guard ref == self.ref else { return }
            let nodes = FileTree.build(from: result.tree)
            tree = .loaded(Tree(nodes: nodes, isTruncated: result.truncated))
            if let selectedPath, FileTree.node(at: selectedPath, in: nodes) != nil {
                await select(path: selectedPath)
            } else if let readme = nodes.first(where: { $0.kind == .file && $0.name.lowercased().hasPrefix("readme") }) {
                await select(path: readme.path)
            } else {
                selectedPath = nil
                file = .idle
            }
        } catch {
            guard ref == self.ref else { return }
            tree = .failed(error)
        }
    }

    public func loadBranches() async {
        // The branch menu is a convenience; the default branch stays usable when this fails.
        guard let first = try? await client.branches(of: repository, page: 1) else { return }
        branches = first.items
    }

    public func select(ref: String) async {
        guard ref != self.ref else { return }
        self.ref = ref
        await loadTree()
    }

    public func select(path: String?) async {
        selectedPath = path
        blame = .idle
        guard let path, let node = tree.value.flatMap({ FileTree.node(at: path, in: $0.nodes) }), node.kind == .file else {
            file = .idle
            return
        }
        guard FileContent.isViewable(size: node.size) else {
            file = .loaded(.tooLarge(size: node.size ?? 0))
            return
        }
        let ref = ref
        file = .loading
        do {
            let data = try await client.fileData(in: repository, path: path, ref: ref)
            guard path == selectedPath, ref == self.ref else { return }
            file = .loaded(FileContent.classify(data, path: path))
        } catch {
            guard path == selectedPath, ref == self.ref else { return }
            file = .failed(error)
        }
    }

    /// Loads who last changed each line of the open text file.
    public func loadBlame() async {
        guard let path = selectedPath, case .text(let text)? = file.value else { return }
        let ref = ref
        blame = .loading
        do {
            let ranges = try await client.blame(of: repository, ref: ref, path: path)
            guard path == selectedPath, ref == self.ref else { return }
            blame = .loaded(BlameLayout.rows(text: text, ranges: ranges))
        } catch {
            guard path == selectedPath, ref == self.ref else { return }
            blame = .failed(error)
        }
    }

    /// The page of this file or folder on github.com.
    public func webURL(for path: String?) -> URL {
        guard let path, let node = tree.value.flatMap({ FileTree.node(at: path, in: $0.nodes) }) else { return repository.htmlUrl }
        return repository.htmlUrl.appending(path: node.kind == .directory ? "tree" : "blob").appending(path: ref).appending(path: path)
    }
}
