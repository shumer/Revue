import Foundation
import GitHubAPI
import Observation

/// A changed file with its diff parsed once.
public struct ReviewFile: Identifiable, Equatable, Sendable {
    public let file: PullRequestFile
    public let lines: [DiffLine]

    public var id: String { file.filename }
    /// Every place of this diff that can take a comment.
    public var anchors: Set<DiffAnchor> { Set(lines.compactMap(\.anchor)) }

    public init(file: PullRequestFile) {
        self.file = file
        lines = file.patch.map(DiffParser.parse) ?? []
    }
}

/// An inline comment written here and not sent yet.
public struct PendingComment: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let path: String
    public let anchor: DiffAnchor
    public let body: String
}

public enum ReviewRules {
    /// Why GitHub would refuse this review, or nil when it can be sent.
    public static func problem(event: ReviewEvent, body: String, pendingCount: Int) -> String? {
        let hasBody = !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch event {
        case .approve: return nil
        case .requestChanges: return hasBody ? nil : "Requesting changes needs a summary that says what to change."
        case .comment: return hasBody || pendingCount > 0 ? nil : "Write a summary or add a comment on a line first."
        }
    }
}

/// The changed files of a pull request, their threads and the review being written.
@MainActor
@Observable
public final class ReviewStore {
    /// GitHub pages files by 100; past this many pages the list is cut and the screen says so.
    static let maxFilePages = 10

    public let ref: PullRequestRef
    public private(set) var files: Loadable<[ReviewFile]> = .idle
    /// True when the pull request changes more files than were loaded.
    public private(set) var filesTruncated = false
    public private(set) var threads: Loadable<[ReviewThread]> = .idle
    public private(set) var pending: [PendingComment] = []
    public let sender = ChangeSender()
    /// True while a review, a reply or a resolve is on its way.
    public var isSending: Bool { sender.isSending }
    /// The last change that GitHub refused. The screen shows it and clears it.
    public var actionError: (any Error)? {
        get { sender.error }
        set { sender.error = newValue }
    }

    private let client: GitHubClient

    public init(ref: PullRequestRef, client: GitHubClient) {
        self.ref = ref
        self.client = client
    }

    public func load() async {
        async let files: Void = loadFiles()
        async let threads: Void = loadThreads()
        _ = await (files, threads)
    }

    public func loadFiles() async {
        if files.value == nil { files = .loading }
        do {
            var all: [PullRequestFile] = []
            var page = 1
            var hasNext = true
            while hasNext, page <= Self.maxFilePages {
                let result = try await client.files(of: ref, page: page)
                all += result.items
                hasNext = result.hasNext
                page += 1
            }
            filesTruncated = hasNext
            files = .loaded(all.map(ReviewFile.init))
        } catch {
            files = .failed(error)
        }
    }

    public func loadThreads() async {
        if threads.value == nil { threads = .loading }
        do {
            var all: [ReviewThread] = []
            var cursor: String?
            repeat {
                let result = try await client.reviewThreads(of: ref, after: cursor)
                all += result.threads
                cursor = result.next
            } while cursor != nil
            threads = .loaded(all)
        } catch {
            threads = .failed(error)
        }
    }

    // MARK: Reading

    public func threads(at anchor: DiffAnchor, in path: String) -> [ReviewThread] {
        (threads.value ?? []).filter { $0.path == path && $0.line == anchor.line && $0.diffSide == anchor.side }
    }

    /// Threads of a file whose line is not in the diff any more: outdated ones, and ones on lines GitHub no longer shows.
    public func detachedThreads(in file: ReviewFile) -> [ReviewThread] {
        let anchors = file.anchors
        return (threads.value ?? []).filter { thread in
            guard thread.path == file.file.filename else { return false }
            guard let line = thread.line else { return true }
            return !anchors.contains(DiffAnchor(line: line, side: thread.diffSide))
        }
    }

    /// The threads a review started, in the order GitHub lists them.
    public func threads(startedBy reviewID: Int) -> [ReviewThread] {
        (threads.value ?? []).filter { $0.reviewID == reviewID }
    }

    public var reviewsWithThreads: Set<Int> {
        Set((threads.value ?? []).compactMap(\.reviewID))
    }

    /// The threads nobody resolved yet.
    public var openThreads: [ReviewThread] {
        (threads.value ?? []).filter { !$0.isResolved }
    }

    public func threadCount(in path: String) -> Int {
        (threads.value ?? []).count { $0.path == path && !$0.isResolved }
    }

    public func pending(at anchor: DiffAnchor, in path: String) -> [PendingComment] {
        pending.filter { $0.path == path && $0.anchor == anchor }
    }

    // MARK: Writing

    /// Keeps a comment for the review. Nothing is sent until the review is submitted.
    public func addPending(_ body: String, at anchor: DiffAnchor, in path: String) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        pending.append(PendingComment(id: UUID(), path: path, anchor: anchor, body: text))
    }

    public func removePending(_ id: UUID) {
        pending.removeAll { $0.id == id }
    }

    /// Sends the review with every pending comment. Returns true when GitHub accepted it.
    public func submit(event: ReviewEvent, body: String, commitID: String) async -> Bool {
        guard ReviewRules.problem(event: event, body: body, pendingCount: pending.count) == nil else { return false }
        let comments = pending.map { ReviewCommentDraft(path: $0.path, line: $0.anchor.line, side: $0.anchor.side, body: $0.body) }
        let sent = await send {
            _ = try await self.client.submitReview(of: self.ref, commitID: commitID, event: event,
                                                   body: body.trimmingCharacters(in: .whitespacesAndNewlines), comments: comments)
        }
        guard sent else { return false }
        pending = []
        await loadThreads()
        return true
    }

    public func reply(_ body: String, to thread: ReviewThread) async -> Bool {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let commentID = thread.replies.first?.databaseId else { return false }
        let sent = await send { try await self.client.reply(to: commentID, in: self.ref, body: text) }
        if sent { await loadThreads() }
        return sent
    }

    /// Replaces the text of a comment on a line. Returns true when GitHub accepted it.
    public func edit(_ id: CommentID, text: String) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        let sent = await send { try await self.client.editComment(id, in: self.ref, body: body) }
        if sent { await loadThreads() }
        return sent
    }

    public func delete(_ id: CommentID) async {
        if await send({ try await self.client.deleteComment(id, in: self.ref) }) { await loadThreads() }
    }

    public func setResolved(_ resolved: Bool, thread: ReviewThread) async {
        let sent = await send { _ = try await self.client.setResolved(resolved, threadID: thread.id) }
        if sent { await loadThreads() }
    }

    private func send(_ change: () async throws -> Void) async -> Bool {
        await sender.run(change) != nil
    }
}
