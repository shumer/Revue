// The Claude app and its sessions are on a Mac only.
#if os(macOS)
import Foundation

/// A session of the Claude app, as far as choosing one needs it. The files hold much more; nothing else is decoded.
public struct ClaudeSession: Decodable, Identifiable, Equatable, Sendable {
    public let sessionId: String
    public let title: String?
    public let cwd: String
    let isArchived: Bool?
    /// Milliseconds since 1970.
    let lastActivityAt: Double?
    /// Set on a session that a schedule started.
    let scheduledTaskId: String?

    public var id: String { sessionId }
    public var link: String { ClaudeReview.sessionLinkPrefix + sessionId }
    /// The folder with "~" for the home folder.
    public var folder: String { (cwd as NSString).abbreviatingWithTildeInPath }
    /// A session without a title yet is named by its folder.
    public var name: String { title.flatMap { $0.isEmpty ? nil : $0 } ?? folder }
}

public enum ClaudeSessionsError: Error, Equatable {
    /// The folder is missing or nothing in it reads as a session: the Claude app is absent or has changed its files.
    case unreadable
}

/// Reads the list of sessions the Claude app keeps on this Mac. The format is the app's own and undocumented,
/// so a failure here must leave pasting a link possible. Nothing is ever written there.
public enum ClaudeSessions {
    public static let folder = URL.applicationSupportDirectory.appending(path: "Claude").appending(path: "claude-code-sessions")

    /// The sessions a person works in, the latest first: no archived ones and no runs of a schedule.
    public static func load(from root: URL = folder) async throws -> [ClaudeSession] {
        // Sessions lie in a folder per account and organization.
        let files = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { $0.lastPathComponent.hasPrefix("local_") && $0.pathExtension == "json" }
        let decoder = JSONDecoder()
        // One broken file, such as one being written right now, only costs its own row.
        let sessions = files.compactMap { try? decoder.decode(ClaudeSession.self, from: Data(contentsOf: $0)) }
        if sessions.isEmpty { throw ClaudeSessionsError.unreadable }
        return sessions
            .filter { $0.isArchived != true && $0.scheduledTaskId == nil }
            .sorted { ($0.lastActivityAt ?? 0) > ($1.lastActivityAt ?? 0) }
    }

    /// The sessions whose title or folder contains the text.
    public static func matching(_ text: String, in sessions: [ClaudeSession]) -> [ClaudeSession] {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return sessions }
        return sessions.filter { $0.name.localizedCaseInsensitiveContains(typed) || $0.folder.localizedCaseInsensitiveContains(typed) }
    }
}
#endif
