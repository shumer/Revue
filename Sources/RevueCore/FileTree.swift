import Foundation
import GitHubAPI

public struct FileNode: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case directory, file, submodule }

    public let path: String
    public let name: String
    public let kind: Kind
    public let size: Int?
    /// Nil for anything that is not a directory, which is what an outline view expects.
    public var children: [FileNode]?

    public var id: String { path }
}

public enum FileTree {
    /// Turns the flat list GitHub returns into nested nodes, directories first, then by name.
    public static func build(from entries: [GitTree.Entry]) -> [FileNode] {
        var childPaths: [String: [String]] = [:]
        var byPath: [String: GitTree.Entry] = [:]
        for entry in entries {
            byPath[entry.path] = entry
            childPaths[parent(of: entry.path), default: []].append(entry.path)
        }

        func nodes(in directory: String) -> [FileNode] {
            (childPaths[directory] ?? []).compactMap { path -> FileNode? in
                guard let entry = byPath[path] else { return nil }
                let kind: FileNode.Kind = switch entry.type {
                case "tree": .directory
                case "commit": .submodule
                default: .file
                }
                return FileNode(path: path, name: String(path.split(separator: "/").last ?? ""), kind: kind, size: entry.size,
                                children: kind == .directory ? nodes(in: path) : nil)
            }
            .sorted { first, second in
                let firstIsDirectory = first.kind == .directory
                if firstIsDirectory != (second.kind == .directory) { return firstIsDirectory }
                return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
        }
        return nodes(in: "")
    }

    /// The files whose path contains every word of the text, case ignored. Those whose name matches come
    /// before those that match only by a folder, and the list stops at `limit`.
    public static func files(matching text: String, in nodes: [FileNode], limit: Int = 200) -> [FileNode] {
        let words = text.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        var byName: [FileNode] = []
        var byPath: [FileNode] = []
        func visit(_ nodes: [FileNode]) {
            for node in nodes {
                if let children = node.children {
                    visit(children)
                } else if node.kind == .file {
                    let path = node.path.lowercased()
                    guard words.allSatisfy({ path.contains($0) }) else { continue }
                    let name = node.name.lowercased()
                    if words.allSatisfy({ name.contains($0) }) { byName.append(node) } else { byPath.append(node) }
                }
            }
        }
        visit(nodes)
        return Array((byName + byPath).prefix(limit))
    }

    public static func node(at path: String, in nodes: [FileNode]) -> FileNode? {
        for node in nodes {
            if node.path == path { return node }
            if path.hasPrefix(node.path + "/"), let found = self.node(at: path, in: node.children ?? []) { return found }
        }
        return nil
    }

    private static func parent(of path: String) -> String {
        path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
    }
}

/// What the viewer can do with a file.
public enum FileContent: Equatable, Sendable {
    case text(String)
    case image(Data)
    case binary
    case tooLarge(size: Int)

    /// Files above this size are not downloaded for viewing.
    public static let sizeLimit = 1_000_000
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "ico", "icns"]

    public static func isViewable(size: Int?) -> Bool {
        (size ?? 0) <= sizeLimit
    }

    public static func classify(_ data: Data, path: String) -> FileContent {
        if imageExtensions.contains((path as NSString).pathExtension.lowercased()) { return .image(data) }
        // A NUL byte never appears in text a person wants to read.
        if data.contains(0) { return .binary }
        guard let text = String(data: data, encoding: .utf8) else { return .binary }
        return .text(text)
    }
}
