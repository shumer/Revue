import Foundation
import Testing
@testable import RevueCore

struct ClaudeSessionsTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "revue-sessions-\(UUID().uuidString)")

    private func write(_ json: String, as name: String) throws {
        let folder = root.appending(path: "account/organization")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: folder.appending(path: name))
    }

    @Test func listsTheSessionsAPersonWorksInTheLatestFirst() async throws {
        try write(#"{"sessionId": "local_old", "title": "Old", "cwd": "/w/a", "isArchived": false, "lastActivityAt": 100, "model": "x"}"#, as: "local_old.json")
        try write(#"{"sessionId": "local_new", "title": "New", "cwd": "/w/b", "isArchived": false, "lastActivityAt": 300}"#, as: "local_new.json")
        try write(#"{"sessionId": "local_bare", "cwd": "/w/bare"}"#, as: "local_bare.json")
        try write(#"{"sessionId": "local_gone", "title": "Gone", "cwd": "/w", "isArchived": true, "lastActivityAt": 400}"#, as: "local_gone.json")
        try write(#"{"sessionId": "local_cron", "title": "News", "cwd": "/w", "isArchived": false, "lastActivityAt": 500, "scheduledTaskId": "news"}"#, as: "local_cron.json")
        try write("{ half a fi", as: "local_broken.json")
        try write(#"{"sessionId": "other", "cwd": "/w"}"#, as: "index.json")

        let sessions = try await ClaudeSessions.load(from: root)
        #expect(sessions.map(\.id) == ["local_new", "local_old", "local_bare"])
        #expect(sessions.map(\.name) == ["New", "Old", "/w/bare"])
        // What is offered must be a link the review accepts.
        #expect(sessions.allSatisfy { ClaudeReview.sessionLink($0.link)?.absoluteString == $0.link })
    }

    @Test func nothingReadableIsAnErrorAndNotAnEmptyList() async throws {
        await #expect(throws: ClaudeSessionsError.unreadable) { try await ClaudeSessions.load(from: root) }
        try write(#"{"id": "a changed format"}"#, as: "local_1.json")
        await #expect(throws: ClaudeSessionsError.unreadable) { try await ClaudeSessions.load(from: root) }
    }

    @Test func onlyArchivedSessionsAreAnEmptyListAndNotAnError() async throws {
        try write(#"{"sessionId": "local_1", "cwd": "/w", "isArchived": true}"#, as: "local_1.json")
        #expect(try await ClaudeSessions.load(from: root).isEmpty)
    }

    @Test func theFilterLooksAtTheTitleAndTheFolder() async throws {
        try write(#"{"sessionId": "local_1", "title": "Notified · NasdaqIR dev", "cwd": "/w/site", "lastActivityAt": 2}"#, as: "local_1.json")
        try write(#"{"sessionId": "local_2", "title": "Traffic", "cwd": "/w/NasdaqIR", "lastActivityAt": 1}"#, as: "local_2.json")
        let sessions = try await ClaudeSessions.load(from: root)
        #expect(ClaudeSessions.matching(" nasdaq ", in: sessions).count == 2)
        #expect(ClaudeSessions.matching("traffic", in: sessions).map(\.id) == ["local_2"])
        #expect(ClaudeSessions.matching("  ", in: sessions) == sessions)
        #expect(ClaudeSessions.matching("zzz", in: sessions).isEmpty)
    }
}
