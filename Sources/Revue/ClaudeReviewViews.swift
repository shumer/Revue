import AppKit
import GitHubAPI
import RevueCore
import SwiftUI

/// Hands a pull request to the Claude app: a worktree of the local clone at its head commit, and a new
/// session in that folder with the review request typed in. Sending it is left to the owner.
struct ClaudeReviewButton: View {
    let pullRequest: PullRequest
    let ref: PullRequestRef
    @Environment(ClaudeReviewStore.self) private var store
    @ViewState private var isWorking = false
    @ViewState private var error: (any Error)?

    var body: some View {
        Button {
            Task { await review() }
        } label: {
            if isWorking {
                ProgressView().controlSize(.small)
            } else {
                // With its words: an icon alone does not say what it starts.
                Label("Review with Claude", systemImage: "sparkles").labelStyle(.titleAndIcon)
            }
        }
        .disabled(isWorking)
        .help("Check this pull request out into a worktree of your local clone and open Claude there with a review request")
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

enum ClaudeAppError: LocalizedError {
    /// Nothing on this Mac answers a "claude://" link.
    case notOpened

    /// Read by `ErrorText`, which lives in the core and cannot know an error of the app.
    var errorDescription: String? {
        "The Claude app did not open. Install it, or start it once so that it registers its links."
    }
}

/// The clones "Review with Claude" knows, in the settings.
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
            if let error = error ?? store.error {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            }
        }
    }
}
