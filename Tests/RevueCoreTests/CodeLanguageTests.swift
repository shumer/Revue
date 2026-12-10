import Testing
@testable import RevueCore

struct CodeLanguageTests {
    @Test func mapsExtensionsAndSpecialFileNames() {
        #expect(CodeLanguage.name(forPath: "Sources/App/Main.swift") == "swift")
        #expect(CodeLanguage.name(forPath: "src/Program.CS") == "csharp")
        #expect(CodeLanguage.name(forPath: "web/app.component.tsx") == "typescript")
        #expect(CodeLanguage.name(forPath: "docker/Dockerfile") == "dockerfile")
        #expect(CodeLanguage.name(forPath: ".editorconfig") == "ini")
    }

    @Test func unknownFilesHaveNoLanguage() {
        #expect(CodeLanguage.name(forPath: "LICENSE") == nil)
        #expect(CodeLanguage.name(forPath: ".gitignore") == nil)
        #expect(CodeLanguage.name(forPath: "data.bin") == nil)
        #expect(CodeLanguage.name(forPath: "") == nil)
    }
}
