import GitHubAPI
import RevueCore
import SwiftUI

extension MergeMethod {
    var title: LocalizedStringKey {
        switch self {
        case .merge: "Create a merge commit"
        case .squash: "Squash and merge"
        case .rebase: "Rebase and merge"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .merge: "All commits are kept and joined to the base branch with a merge commit."
        case .squash: "All commits become one commit on the base branch."
        case .rebase: "All commits are replayed onto the base branch, without a merge commit."
        }
    }
}

/// The buttons that change a pull request, under its header. Each names what it does.
struct PullRequestActionsBar: View {
    let store: PullRequestStore
    let pullRequest: PullRequest

    @ViewState private var isMerging = false
    @ViewState private var isConfirmingClose = false
    @ViewState private var isConfirmingDelete = false
    @ViewState private var isChoosingReviewer = false

    var body: some View {
        // Wraps: four reviewers and the buttons do not fit one line of a narrow window.
        FlowLayout(spacing: 8, lineSpacing: 6) {
            switch pullRequest.status {
            case .open, .draft:
                // Prominent only when GitHub would take the merge; in a review queue it mostly would not.
                if pullRequest.mergeableState == "clean" {
                    mergeButton.buttonStyle(.borderedProminent)
                } else {
                    mergeButton
                }
                Button("Close pull request") { isConfirmingClose = true }
            case .closed:
                Button("Reopen pull request") { Task { await store.setOpen(true) } }
            case .merged:
                if let branch = store.deletableBranch {
                    Button("Delete branch \(branch)...", role: .destructive) { isConfirmingDelete = true }
                }
            }
            if pullRequest.status == .open || pullRequest.status == .draft {
                reviewers
            }
            if store.sender.isSending { ProgressView().controlSize(.small) }
        }
        .controlSize(.small)
        .disabled(store.sender.isSending)
        .task { await store.loadMergeSettings() }
        .sheet(isPresented: $isMerging) {
            MergeSheet(store: store, pullRequest: pullRequest)
        }
        .confirmationDialog("Close pull request #\(String(pullRequest.number))?", isPresented: $isConfirmingClose) {
            Button("Close pull request", role: .destructive) { Task { await store.setOpen(false) } }
        } message: {
            Text("Nothing is merged. It can be reopened later.")
        }
        .confirmationDialog("Delete branch \(pullRequest.head.ref)?", isPresented: $isConfirmingDelete) {
            Button("Delete branch", role: .destructive) { Task { await store.deleteBranch() } }
        } message: {
            Text("The branch is removed from GitHub. Its commits stay in the base branch, and GitHub can restore the branch from the pull request page.")
        }
        .refusalAlert(store.sender, isHeld: isMerging)
    }

    private var mergeButton: some View {
        Button("Merge...") { isMerging = true }
            .disabled(pullRequest.mergeable == false || pullRequest.status == .draft)
            .help(pullRequest.status == .draft ? "A draft cannot be merged. Mark it ready on GitHub first." : "Choose how to merge")
    }

    @ViewBuilder
    private var reviewers: some View {
        Text("Reviewers:").foregroundStyle(.secondary)
        // Where everyone stands: who gave a verdict, then who was asked and has not answered.
        ForEach(store.verdicts) { verdict in
            chip(verdict.reviewer) {
                Image(systemName: verdict.approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(verdict.approved ? Color.added : Color.removed)
            }
            .help(verdict.approved ? "\(verdict.reviewer.login) approved" : "\(verdict.reviewer.login) requested changes")
            .accessibilityLabel(verdict.approved ? "\(verdict.reviewer.login) approved" : "\(verdict.reviewer.login) requested changes")
        }
        ForEach(pullRequest.requestedReviewers ?? [], id: \.login) { reviewer in
            // Taking a request back tells the person, so it is a menu item that says so, not a small cross.
            Menu {
                Button("Take back the review request from \(reviewer.login)") {
                    Task { await store.setReviewRequested(false, login: reviewer.login) }
                }
            } label: {
                chip(reviewer) { Image(systemName: "clock").foregroundStyle(.secondary) }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("\(reviewer.login) was asked for a review. Click to take the request back.")
        }
        Button("Request review...") { isChoosingReviewer = true }
            .popover(isPresented: $isChoosingReviewer, arrowEdge: .bottom) {
                ReviewerPicker(store: store, requested: Set((pullRequest.requestedReviewers ?? []).map(\.login)),
                               author: pullRequest.user?.login) {
                    isChoosingReviewer = false
                }
            }
    }

    private func chip(_ person: Owner, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 4) {
            AvatarView(url: person.avatarUrl, size: 16)
            Text(person.login).lineLimit(1)
            mark().font(.caption)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.quaternary, in: Capsule())
        // A login is shown whole; the row wraps instead of squeezing it.
        .fixedSize()
    }
}

/// Picks a person to ask for a review. Asking sends them a notification, so each row names the action.
struct ReviewerPicker: View {
    let store: PullRequestStore
    let requested: Set<String>
    let author: String?
    let done: () -> Void

    @ViewState private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Filter or type a login", text: $filter)
                .textFieldStyle(.roundedBorder)
            switch store.reviewerCandidates {
            case .idle, .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            case .failed(let error):
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.secondary)
            case .loaded(let people):
                let typed = filter.trimmingCharacters(in: .whitespaces)
                let shown = people.filter { person in
                    person.login != author && !requested.contains(person.login)
                        && (typed.isEmpty || person.login.localizedCaseInsensitiveContains(typed))
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(shown, id: \.login) { person in
                            row(person.login, avatar: person.avatarUrl)
                        }
                        // The list holds the first 100 people; anyone else can be asked by login.
                        if !typed.isEmpty, !shown.contains(where: { $0.login.caseInsensitiveCompare(typed) == .orderedSame }) {
                            row(typed, avatar: nil)
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
        .padding(12)
        .frame(width: 300)
        .task { await store.loadReviewerCandidates() }
    }

    private func row(_ login: String, avatar: URL?) -> some View {
        Button {
            done()
            Task { await store.setReviewRequested(true, login: login) }
        } label: {
            HStack(spacing: 8) {
                AvatarView(url: avatar, size: 18)
                Text("Request review from \(login)")
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 3)
    }
}

/// The last step before a merge: the method, and a button that names it.
struct MergeSheet: View {
    let store: PullRequestStore
    let pullRequest: PullRequest

    @ViewState private var method: MergeMethod?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let methods = store.mergeSettings?.methods ?? MergeMethod.allCases
        let chosen = method ?? methods.first ?? .merge
        VStack(alignment: .leading, spacing: 12) {
            Text("Merge #\(String(pullRequest.number)) into \(pullRequest.base.ref)").font(.headline)
            Text(pullRequest.title).foregroundStyle(.secondary).lineLimit(2)
            Picker("Method", selection: Binding(get: { chosen }, set: { method = $0 })) {
                ForEach(methods, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            Text(chosen.explanation).font(.callout).foregroundStyle(.secondary)
            if pullRequest.mergeableState == "blocked" {
                Label("GitHub reports this as blocked by a required review or check, and will likely refuse.", systemImage: "lock")
                    .font(.callout).foregroundStyle(Color.caution)
            }
            if let error = store.sender.error {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            }
            Text("A merge cannot be undone from here.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(chosen.title) {
                    Task {
                        if await store.merge(method: chosen) { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.sender.isSending)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onDisappear { store.sender.error = nil }
    }
}

/// The form for a new pull request.
struct NewPullRequestSheet: View {
    @ViewState private var store: NewPullRequestStore
    /// Called with the new pull request after GitHub created it.
    private let onCreated: (PullRequestRef) async -> Void
    @Environment(\.dismiss) private var dismiss

    init(repository: Repository, viewer: String?, client: GitHubClient, onCreated: @escaping (PullRequestRef) async -> Void) {
        _store = ViewState(initialValue: NewPullRequestStore(repository: repository, viewer: viewer, client: client))
        self.onCreated = onCreated
    }

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 12) {
            Text("New pull request").font(.headline)
            switch store.repositories {
            case .idle, .loading:
                ProgressView().controlSize(.small)
            case .failed(let error):
                ErrorStateView(error: error) { await store.load() }
            case .loaded(let repositories):
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                    side("Changes from", repositories: repositories, repository: store.source, branches: store.sourceBranches,
                         branch: $store.head) { await store.select(source: $0) }
                    side("Into", repositories: repositories, repository: store.target, branches: store.targetBranches,
                         branch: $store.base) { await store.select(target: $0) }
                }
                if repositories.count == 1 {
                    Text("This repository is not a fork and you have no fork of it, so both branches are in \(store.repository.fullName).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            TextField("Title", text: $store.title)
                .textFieldStyle(.roundedBorder)
            BorderedTextEditor(text: $store.body, label: "Description", minHeight: 140)
            Toggle("Create as draft", isOn: $store.draft)
            if let error = store.sender.error {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            } else if let problem = store.problem {
                Text(problem).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(store.draft ? "Create draft pull request" : "Create pull request") {
                    Task {
                        guard let ref = await store.create() else { return }
                        dismiss()
                        await onCreated(ref)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(store.problem != nil || store.sender.isSending)
            }
        }
        .padding(20)
        .frame(width: 620)
        .task { await store.load() }
    }

    /// One row of the form: which repository and which branch in it.
    private func side(_ title: LocalizedStringKey, repositories: [Repository], repository: Repository, branches: Loadable<[String]>,
                      branch: Binding<String?>, select: @escaping (Repository) async -> Void) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Picker("Repository", selection: Binding(get: { repository.id }, set: { id in
                guard let chosen = repositories.first(where: { $0.id == id }) else { return }
                Task { await select(chosen) }
            })) {
                ForEach(repositories) { Text($0.fullName).tag($0.id) }
            }
            .labelsHidden()
            .disabled(repositories.count == 1)
            switch branches {
            case .idle, .loading:
                ProgressView().controlSize(.small)
            case .failed(let error):
                Text(ErrorText.describe(error)).font(.caption).foregroundStyle(.red).lineLimit(2)
            case .loaded(let names):
                Picker("Branch", selection: branch) {
                    Text("Choose a branch").tag(String?.none)
                    ForEach(names, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .labelsHidden()
                .help(names.count == 100 ? "Only the first 100 branches are listed" : "Branch")
            }
        }
    }
}
