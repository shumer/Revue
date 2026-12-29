import AppKit
import GitHubAPI
import RevueCore
import SwiftUI

/// Hands a pull request to the Claude app, in one of two ways: the owner's own session for the repository, with the
/// request on the clipboard, or a new session in a worktree of the local clone, with the request typed in.
/// Sending it is left to the owner.
struct ClaudeReviewButton: View {
    let pullRequest: PullRequest
    let ref: PullRequestRef
    @Environment(ClaudeReviewStore.self) private var store
    @ViewState private var isWorking = false
    @ViewState private var isChoosingAgent = false
    @ViewState private var error: (any Error)?

    var body: some View {
        Menu {
            Button("Ask my agent (paste with ⌘V)") {
                if let agent = store.agent(for: ref.repository) { ask(agent) } else { isChoosingAgent = true }
            }
            Button("New session in a worktree") { Task { await review() } }
        } label: {
            if isWorking {
                ProgressView().controlSize(.small)
            } else {
                // With its words: an icon alone does not say what it starts.
                Label("Review with Claude", systemImage: "sparkles").labelStyle(.titleAndIcon)
            }
        }
        .disabled(isWorking)
        .help("Copy a review request and open your own Claude session, or start a new one in a worktree of your local clone")
        .sheet(isPresented: $isChoosingAgent) { ReviewAgentSheet(repository: ref.repository, onSave: ask) }
        .alert("Could not start the review", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error.map(ErrorText.describe) ?? "")
        }
        .task(id: pullRequest.status) {
            // A pull request that is over needs no copy any more.
            guard pullRequest.status == .merged || pullRequest.status == .closed else { return }
            do { try await store.remove(ref) } catch { self.error = error }
        }
    }

    /// A link cannot carry text into a session that exists, so the request goes by the clipboard.
    private func ask(_ agent: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ClaudeReview.agentPrompt(for: pullRequest, ref: ref), forType: .string)
        if !NSWorkspace.shared.open(agent) { error = ClaudeAppError.notOpened }
    }

    private func review() async {
        isWorking = true
        defer { isWorking = false }
        do {
            if store.folder(for: ref.repository) == nil {
                guard let folder = chooseFolder() else { return }
                try await store.setFolder(folder, for: ref.repository)
            }
            let worktree = try await store.prepare(pullRequest, ref: ref)
            guard let link = ClaudeReview.link(folder: worktree, prompt: ClaudeReview.prompt(for: pullRequest, ref: ref)),
                  NSWorkspace.shared.open(link) else { throw ClaudeAppError.notOpened }
        } catch {
            self.error = error
        }
    }

    private func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose your local clone of \(ref.repository) or of your fork of it. Revue remembers it and never changes its files or branch."
        panel.prompt = "Use this clone"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Asks once per repository which Claude session reviews it.
private struct ReviewAgentSheet: View {
    let repository: String
    let onSave: (URL) -> Void

    @Environment(ClaudeReviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var sessions: Loadable<[ClaudeSession]> = .loading
    @ViewState private var filter = ""
    @ViewState private var link = ""
    @ViewState private var error: (any Error)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your review agent for \(repository)").font(.headline)
            Text("Choose the Claude session that reviews this repository. Revue remembers it, copies the review request and opens the session: paste it there with ⌘V and send.")
                .foregroundStyle(.secondary)
            PickerList(filter: $filter, prompt: "Search by title or folder", items: sessions, width: 440, padding: 0) { sessions in
                let found = ClaudeSessions.matching(filter, in: sessions)
                ForEach(found) { session in
                    PickerRow(isChosen: false, action: { save(session.link, name: session.name) }) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: session.name).lineLimit(1)
                            Text(verbatim: session.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                if found.isEmpty {
                    Text("No sessions match").font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("Or paste the link of a session").font(.callout).foregroundStyle(.secondary)
            TextField("Session link", text: $link, prompt: Text(verbatim: "claude://claude.ai/epitaxy/..."))
            if let error {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save and open") { save(link) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(link.isEmpty)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 480)
        .task {
            do { sessions = .loaded(try await ClaudeSessions.load()) } catch { sessions = .failed(error) }
        }
    }

    private func save(_ link: String, name: String? = nil) {
        do {
            try store.setAgent(link, name: name, for: repository)
            guard let agent = store.agent(for: repository) else { return }
            dismiss()
            onSave(agent)
        } catch {
            self.error = error
        }
    }
}

enum ClaudeAppError: LocalizedError {
    /// Nothing on this Mac answers a "claude://" link.
    case notOpened

    /// Read by `ErrorText`, which lives in the core and cannot know an error of the app.
    var errorDescription: String? {
        "The Claude app did not open. Install it, or start it once so that it registers its links."
    }
}

/// The clones and the agents "Review with Claude" knows, in the settings.
struct ClaudeReviewSettingsSection: View {
    @Environment(ClaudeReviewStore.self) private var store
    @ViewState private var error: (any Error)?

    var body: some View {
        Section("Review with Claude") {
            if store.folders.isEmpty {
                Text("No local clone is chosen yet. The button on a pull request asks for it the first time.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.folders.keys.sorted(), id: \.self) { repository in
                LabeledContent {
                    Button("Forget") {
                        Task {
                            do { try await store.forget(repository) } catch { self.error = error }
                        }
                    }
                    .help("Forget this clone and remove the review copies made from it")
                } label: {
                    Text(verbatim: repository)
                    Text(verbatim: store.folders[repository] ?? "").lineLimit(1).truncationMode(.middle)
                }
            }
            ForEach(store.agents.keys.sorted(), id: \.self) { repository in
                LabeledContent {
                    Button("Forget") {
                        do { try store.forgetAgent(for: repository) } catch { self.error = error }
                    }
                    .help("Forget this session. The button on a pull request asks for another one")
                } label: {
                    Text("Agent for \(repository)")
                    Text(verbatim: store.agents[repository].map { $0.name ?? $0.link } ?? "").lineLimit(1).truncationMode(.middle)
                }
            }
            if let error = error ?? store.error {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            }
        }
    }
}
