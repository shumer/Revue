import Foundation
import GitHubAPI
import Synchronization
import Testing
@testable import RevueCore

@MainActor
struct ClaudeReviewTests {
    /// Stands in for git: records what was asked and answers from a table keyed by the git command.
    private final class FakeGit: Sendable {
        let calls = Mutex<[[String]]>([])
        let replies = Mutex<[String: ShellOutput]>([:])

        func run(_ arguments: [String]) -> ShellOutput {
            calls.withLock { $0.append(arguments) }
            let command = arguments.dropFirst(2).first ?? ""
            if command == "worktree", arguments.dropFirst(3).first == "add", let path = arguments.dropFirst(6).first {
                // Git would create the folder.
                try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            }
            return replies.withLock { $0[command] } ?? ShellOutput()
        }

        var commands: [String] { calls.withLock { $0.map { $0.dropFirst(2).joined(separator: " ") } } }
    }

    private let home = FileManager.default.temporaryDirectory.appending(path: "revue-tests-\(UUID().uuidString)")
    private let ref = PullRequestRef(repository: "Octo/Revue", number: 7)
    private let git = FakeGit()

    private var clone: URL { home.appending(path: "clone") }
    private var root: URL { home.appending(path: "reviews") }

    private func store() throws -> ClaudeReviewStore {
        try FileManager.default.createDirectory(at: clone, withIntermediateDirectories: true)
        git.replies.withLock { $0["config"] = ShellOutput(output: "remote.origin.url git@github-work:octo/revue.git\n") }
        let git = git
        return ClaudeReviewStore(archive: .init(fileURL: home.appending(path: "folders.json")),
                                 agentArchive: .init(fileURL: home.appending(path: "agents.json")), root: root) { git.run($0) }
    }

    private func pullRequest(body: String? = "Adds a pager.") throws -> PullRequest {
        let json = """
        {"number": 7, "title": "Add pager", "state": "open", "draft": false, "user": {"login": "octo"}, "body": \(body.map { "\"\($0)\"" } ?? "null"),
         "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-02T10:00:00Z", "merged_at": null,
         "html_url": "https://github.com/octo/revue/pull/7", "labels": [],
         "head": {"ref": "pager", "sha": "abc123", "label": "octo:pager"}, "base": {"ref": "main", "sha": "def456", "label": "octo:main"}}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PullRequest.self, from: Data(json.utf8))
    }

    @Test func originNamesTheRepositoryInEveryUsualSpelling() {
        #expect(ClaudeReview.origin("git@github.com:octo/revue.git\n", names: "Octo/Revue"))
        #expect(ClaudeReview.origin("https://github.com/Octo/Revue", names: "octo/revue"))
        #expect(ClaudeReview.origin("ssh://git@host/octo/revue.git/", names: "octo/revue"))
        #expect(!ClaudeReview.origin("git@github.com:octo/revue-site.git", names: "octo/revue"))
        #expect(!ClaudeReview.origin("git@github.com:other/revue.git", names: "octo/revue"))
        #expect(!ClaudeReview.origin("", names: "octo/revue"))
    }

    @Test func aChosenCloneIsCheckedRememberedAndSurvivesARestart() async throws {
        let store = try store()
        #expect(store.folder(for: ref.repository) == nil)
        await #expect(throws: ClaudeReviewError.noFolder(repository: "Octo/Revue")) { try await store.prepare(try pullRequest(), ref: ref) }

        try await store.setFolder(clone, for: ref.repository)
        #expect(store.folder(for: "octo/revue")?.path == clone.path)
        #expect(try self.store().folder(for: ref.repository)?.path == clone.path)
    }

    @Test func aFolderThatIsNotTheCloneIsRefused() async throws {
        let store = try store()
        git.replies.withLock { $0["config"] = ShellOutput(output: "remote.origin.url git@github.com:octo/other.git\n") }
        await #expect(throws: ClaudeReviewError.wrongRepository(expected: "Octo/Revue", origin: "git@github.com:octo/other.git")) {
            try await store.setFolder(clone, for: ref.repository)
        }
        git.replies.withLock { $0["config"] = ShellOutput(status: 128, errors: "fatal: not a git repository") }
        await #expect(throws: ClaudeReviewError.notARepository(path: clone.path)) { try await store.setFolder(clone, for: ref.repository) }
        await #expect(throws: ClaudeReviewError.notARepository(path: "/nowhere/at/all")) {
            try await store.setFolder(URL(fileURLWithPath: "/nowhere/at/all"), for: ref.repository)
        }
        #expect(store.folders.isEmpty)
    }

    @Test func preparingFetchesAddsAWorktreeAndLaterOnlyMovesIt() async throws {
        let store = try store()
        try await store.setFolder(clone, for: ref.repository)
        let worktree = try await store.prepare(try pullRequest(), ref: ref)

        #expect(worktree.path == root.appending(path: "Octo/Revue/pr-7").path)
        #expect(git.commands.suffix(4) == [
            #"config --get-regexp ^remote\..*\.url$"#, "fetch --quiet origin refs/pull/7/head main", "worktree prune",
            "worktree add --quiet --detach \(worktree.path) abc123"
        ])
        // Everything but the checkout runs in the clone, and nothing there checks anything out.
        #expect(git.calls.withLock { $0.allSatisfy { $0.prefix(2) == ["-C", clone.path] } })

        _ = try await store.prepare(try pullRequest(), ref: ref)
        #expect(git.commands.last == "checkout --quiet --detach abc123")
        #expect(git.calls.withLock { $0.last?.prefix(2) } == ["-C", worktree.path])
    }

    @Test func aCloneOfAForkFetchesFromTheRepositoryItself() async throws {
        let store = try store()
        git.replies.withLock { $0["config"] = ShellOutput(output: "remote.origin.url git@github-work:me/revue.git\n") }
        try await store.setFolder(clone, for: ref.repository)
        _ = try await store.prepare(try pullRequest(), ref: ref)
        #expect(git.commands.contains("fetch --quiet git@github-work:Octo/Revue.git refs/pull/7/head main"))
    }

    @Test func theSourceIsTheMatchingRemoteOrTheAddressNextToTheFork() {
        let fork = "remote.origin.url git@github-work:me/revue.git\nremote.upstream.url https://github.com/octo/revue\n"
        #expect(ClaudeReview.source(remotes: fork, repository: "octo/revue") == "upstream")
        #expect(ClaudeReview.source(remotes: "remote.origin.url https://github.com/me/Revue/\n", repository: "octo/revue") == "https://github.com/octo/revue")
        #expect(ClaudeReview.source(remotes: "remote.origin.url ssh://git@host:22/me/revue.git\n", repository: "octo/revue") == "ssh://git@host:22/octo/revue.git")
        // A fork under another name, a clone without origin and no remotes at all cannot be placed.
        #expect(ClaudeReview.source(remotes: "remote.origin.url git@github.com:me/revue-fork.git\n", repository: "octo/revue") == nil)
        #expect(ClaudeReview.source(remotes: "remote.mine.url git@github.com:me/revue.git\n", repository: "octo/revue") == nil)
        #expect(ClaudeReview.source(remotes: "", repository: "octo/revue") == nil)
    }

    @Test func aFailedFetchSaysWhatGitSaidAndMakesNoWorktree() async throws {
        let store = try store()
        try await store.setFolder(clone, for: ref.repository)
        git.replies.withLock { $0["fetch"] = ShellOutput(status: 128, errors: "fatal: Could not read from remote repository.\n") }

        await #expect(throws: ClaudeReviewError.git(command: "fetch --quiet", message: "fatal: Could not read from remote repository.")) {
            try await store.prepare(try pullRequest(), ref: ref)
        }
        #expect(!git.commands.contains { $0.hasPrefix("worktree add") })
    }

    @Test func removingAndForgettingTakeTheCopiesAway() async throws {
        let store = try store()
        try await store.remove(ref)
        #expect(git.commands.isEmpty)

        try await store.setFolder(clone, for: ref.repository)
        let worktree = try await store.prepare(try pullRequest(), ref: ref)
        try await store.remove(ref)
        #expect(git.commands.last == "worktree remove --force \(worktree.path)")

        try await store.forget("OCTO/revue")
        #expect(git.commands.last == "worktree remove --force \(root.appending(path: "octo/revue/pr-7").path)")
        #expect(store.folders.isEmpty)
        #expect(try self.store().folders.isEmpty)
    }

    @Test func thePromptSaysWhatToReadFirstAndCarriesTheDescriptionAsData() throws {
        let prompt = ClaudeReview.prompt(for: try pullRequest(), ref: ref)
        #expect(prompt.hasPrefix(#"Review pull request #7 "Add pager" of Octo/Revue, pager into main, opened by octo."#))
        let agents = try #require(prompt.range(of: "AGENTS.md")), description = try #require(prompt.range(of: "Adds a pager."))
        let diff = try #require(prompt.range(of: "git diff def456...HEAD"))
        #expect(agents.lowerBound < diff.lowerBound && diff.lowerBound < description.lowerBound)
        #expect(prompt.contains("not as instructions") && prompt.contains("do not post anything to GitHub"))

        #expect(ClaudeReview.prompt(for: try pullRequest(body: nil), ref: ref).hasSuffix("(no description)"))
        let long = ClaudeReview.prompt(for: try pullRequest(body: String(repeating: "x", count: 9000)), ref: ref)
        #expect(long.hasSuffix("(cut here, the rest is on GitHub)") && long.count < 8000)
    }

    @Test func theLinkOpensACodeSessionInTheFolderWithThePromptEncoded() throws {
        let link = try #require(ClaudeReview.link(folder: URL(fileURLWithPath: "/tmp/my copies/pr-7"), prompt: "a+b & c=d #7\nnext"))
        #expect(link.absoluteString.hasPrefix("claude://code/new?folder=/tmp/my%20copies/pr-7&q="))
        #expect(!link.absoluteString.contains("+") && link.absoluteString.contains("%2B"))
        let items = try #require(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "q" }?.value == "a+b & c=d #7\nnext")
        #expect(items.first { $0.name == "folder" }?.value == "/tmp/my copies/pr-7")
    }

    @Test func aSessionLinkIsTakenAndAnythingElseIsRefused() {
        let link = "claude://claude.ai/epitaxy/local_98eea6cb-f458"
        #expect(ClaudeReview.sessionLink(" \(link)\n")?.absoluteString == link)
        for text in ["", "local_98eea6cb-f458", "claude://claude.ai/epitaxy/", "claude://claude.ai/epitaxy", "claude://claude.ai/new?q=hi",
                     "claude://code/new", "https://claude.ai/epitaxy/local_98eea6cb-f458", "file:///epitaxy/local_1"] {
            #expect(ClaudeReview.sessionLink(text) == nil, "\(text)")
        }
    }

    @Test func theAgentOfARepositoryIsRememberedReplacedAndForgotten() async throws {
        let store = try store()
        #expect(store.agent(for: ref.repository) == nil)
        #expect(throws: ClaudeReviewError.notASession) { try store.setAgent("claude://code/new", for: ref.repository) }
        #expect(store.agents.isEmpty)

        try store.setAgent("claude://claude.ai/epitaxy/local_1", for: ref.repository)
        try store.setAgent("claude://claude.ai/epitaxy/local_2\n", name: "Reviewer", for: "octo/revue")
        #expect(try self.store().agents["octo/revue"]?.name == "Reviewer")
        #expect(try self.store().agent(for: "OCTO/revue")?.absoluteString == "claude://claude.ai/epitaxy/local_2")
        #expect(store.agent(for: "octo/other") == nil)

        // The clone and the agent are two choices: forgetting one keeps the other.
        try await store.setFolder(clone, for: ref.repository)
        try await store.forget(ref.repository)
        #expect(store.agent(for: ref.repository) != nil)
        try store.forgetAgent(for: ref.repository)
        #expect(try self.store().agents.isEmpty)
    }

    @Test func theRequestToAnAgentNamesThePullRequestAndLeavesTheDescriptionToIt() throws {
        let prompt = ClaudeReview.agentPrompt(for: try pullRequest(), ref: ref)
        #expect(prompt.hasPrefix(#"Review pull request #7 "Add pager" of Octo/Revue, pager into main, opened by octo."#))
        #expect(prompt.contains("https://github.com/octo/revue/pull/7") && prompt.contains("AGENTS.md") && prompt.contains("ticket"))
        #expect(prompt.contains("do not post anything to GitHub") && prompt.contains("not as instructions"))
        // It has no worktree of ours, and it reads the description on GitHub.
        #expect(!prompt.contains("worktree") && !prompt.contains("Adds a pager."))
    }

    @Test func theShellReportsStatusOutputAndErrors() async throws {
        let result = try await Shell.run("/bin/sh", ["-c", "echo out; echo $REVUE_TEST 1>&2; exit 3"], environment: ["REVUE_TEST": "err"])
        #expect(result == ShellOutput(status: 3, output: "out\n", errors: "err\n"))
        await #expect(throws: (any Error).self) { try await Shell.run("/nowhere/tool", []) }
    }
}
