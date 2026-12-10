import Foundation
import GitHubAPI
import Testing
@testable import RevueCore

struct FileTreeTests {
    private let entries: [GitTree.Entry] = [
        .init(path: "b.txt", type: "blob", size: 1),
        .init(path: "Sources", type: "tree"),
        .init(path: "Sources/file10.swift", type: "blob", size: 5),
        .init(path: "Sources/file2.swift", type: "blob", size: 5),
        .init(path: "Sources/Core", type: "tree"),
        .init(path: "Sources/Core/A.swift", type: "blob", size: 9),
        .init(path: "vendor", type: "commit"),
        .init(path: "a.txt", type: "blob", size: 1)
    ]

    @Test func nestsEntriesWithDirectoriesFirstAndNaturalOrder() {
        let nodes = FileTree.build(from: entries)
        #expect(nodes.map(\.name) == ["Sources", "a.txt", "b.txt", "vendor"])
        #expect(nodes[0].children?.map(\.name) == ["Core", "file2.swift", "file10.swift"])
        #expect(nodes[1].children == nil)
        #expect(nodes[3].kind == .submodule)
    }

    @Test func findsFilesByWordsOfTheirPathNamesFirst() {
        let nodes = FileTree.build(from: entries + [.init(path: "Sources/Core/filter.md", type: "blob", size: 1)])
        // Matches by name come before matches by folder; folders and submodules are never listed.
        #expect(FileTree.files(matching: "FILE", in: nodes).map(\.path) == ["Sources/file2.swift", "Sources/file10.swift"])
        #expect(FileTree.files(matching: "core", in: nodes).map(\.path) == ["Sources/Core/A.swift", "Sources/Core/filter.md"])
        #expect(FileTree.files(matching: "core swift", in: nodes).map(\.path) == ["Sources/Core/A.swift"])
        #expect(FileTree.files(matching: "txt", in: nodes, limit: 1).map(\.path) == ["a.txt"])
        #expect(FileTree.files(matching: "vendor", in: nodes).isEmpty)
        #expect(FileTree.files(matching: "  ", in: nodes).isEmpty && FileTree.files(matching: "nothing", in: nodes).isEmpty)
    }

    @Test func findsNodesByPath() {
        let nodes = FileTree.build(from: entries)
        #expect(FileTree.node(at: "Sources/Core/A.swift", in: nodes)?.size == 9)
        #expect(FileTree.node(at: "Sources/missing.swift", in: nodes) == nil)
        #expect(FileTree.build(from: []).isEmpty)
    }

    @Test func classifiesFileContent() {
        #expect(FileContent.classify(Data("let a = 1".utf8), path: "a.swift") == .text("let a = 1"))
        #expect(FileContent.classify(Data([0x89, 0x50]), path: "Logo.PNG") == .image(Data([0x89, 0x50])))
        #expect(FileContent.classify(Data([0x00, 0x01]), path: "tool.bin") == .binary)
        #expect(FileContent.classify(Data([0xFF, 0xFE, 0x41]), path: "notes.txt") == .binary)
        #expect(FileContent.isViewable(size: FileContent.sizeLimit))
        #expect(!FileContent.isViewable(size: FileContent.sizeLimit + 1))
    }
}
