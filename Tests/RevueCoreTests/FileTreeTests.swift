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
