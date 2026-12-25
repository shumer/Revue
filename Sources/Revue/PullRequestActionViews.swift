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

/// Merging, closing, reopening and deleting the branch: a card of its own under the checks, where the
/// decision is made, with what GitHub says about merging right above the buttons.
struct MergeCard: View {
    let store: PullRequestStore
    let pullRequest: PullRequest
    /// Held by the screen, which keeps its own alert back while the merge sheet shows the same error.
    @Binding var isMerging: Bool
    /// A section of the side column instead of a card in the conversation.
    var isPlain = false

    @ViewState private var isConfirmingClose = false
    @ViewState private var isConfirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch pullRequest.status {
            case .open, .draft:
                standingLines
                if isPlain {
                    // The one thing this section is for takes the whole width; what else can be done sits under it.
                    mergeButton(fillsWidth: true)
                    HStack(spacing: 8) {
                        closeButton(isCompact: true)
                        draftButton(isCompact: true)
                    }
                    if store.sender.isSending { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                } else {
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        mergeButton(fillsWidth: false)
                        closeButton(isCompact: false)
                        draftButton(isCompact: false)
                        if store.sender.isSending { ProgressView().controlSize(.small) }
                    }
                }
            case .closed:
                Label("This pull request was closed without merging.", systemImage: "xmark.circle")
                    .foregroundStyle(.secondary)
                Button("Reopen pull request", systemImage: "arrow.uturn.backward.circle") { Task { await store.setOpen(true) } }
            case .merged:
                Label("This pull request was merged.", systemImage: "arrow.triangle.merge")
                    .foregroundStyle(.secondary)
                if let branch = store.deletableBranch {
                    Button("Delete branch \(branch)...", systemImage: "trash") { isConfirmingDelete = true }
                }
            }
        }
        // What is decided about a pull request is decided here, so these are not the pale system buttons.
        .buttonStyle(ActionButtonStyle())
        .section(isPlain: isPlain)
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
    }

    /// Why the button is off, or what it does when it is on.
    private var mergeHelp: LocalizedStringKey {
        if pullRequest.status == .draft { return "A draft cannot be merged. Mark it ready for review first." }
        if pullRequest.mergeable == false { return "The branch has conflicts with the base branch. Resolve them first." }
        if standing == .blocked { return "GitHub will refuse unless you may bypass the branch rules." }
        return "Choose how to merge"
    }

    private var standing: MergeStanding { MergeStanding(mergeable: pullRequest.mergeable, state: pullRequest.mergeableState) }

    /// Filled only when GitHub would take the merge; in a review queue it mostly would not.
    private func mergeButton(fillsWidth: Bool) -> some View {
        // A draft is off whatever the rules say, so "anyway" would promise something it cannot do.
        Button(pullRequest.status == .draft ? MergeStanding.ready.mergeButtonTitle : standing.mergeButtonTitle, systemImage: "arrow.triangle.merge") { isMerging = true }
            .buttonStyle(ActionButtonStyle(tint: pullRequest.mergeableState == "clean" ? .added : nil, fillsWidth: fillsWidth))
            .disabled(pullRequest.mergeable == false || pullRequest.status == .draft)
            .help(mergeHelp)
    }

    private func closeButton(isCompact: Bool) -> some View {
        Button("Close pull request", systemImage: "xmark.circle") { isConfirmingClose = true }
            .buttonStyle(ActionButtonStyle(isCompact: isCompact, fillsWidth: isCompact))
            .help("Close without merging. It can be reopened later.")
    }

    @ViewBuilder
    private func draftButton(isCompact: Bool) -> some View {
        if pullRequest.nodeId != nil {
            if pullRequest.status == .draft {
                Button("Ready for review", systemImage: "eye") { Task { await store.setDraft(false) } }
                    .buttonStyle(ActionButtonStyle(isCompact: isCompact, fillsWidth: isCompact))
                    .help("Mark this draft as ready: it can then be merged, and the reviewers are told")
            } else {
                Button("Convert to draft", systemImage: "pencil.circle") { Task { await store.setDraft(true) } }
                    .buttonStyle(ActionButtonStyle(isCompact: isCompact, fillsWidth: isCompact))
                    .help("Say that this is still being worked on. A draft cannot be merged.")
            }
        }
    }

    /// What GitHub says about merging: the verdict in a few words, and the reason under it.
    private var standingLines: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: standing.systemImage).foregroundStyle(standing.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(standing.title).fontWeight(.medium)
                Text(standing.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension MergeStanding {
    var title: LocalizedStringKey {
        switch self {
        case .checking: "Checking whether this can be merged"
        case .conflicts: "This branch has conflicts"
        case .ready: "Ready to merge"
        case .blocked: "Merging is blocked"
        case .behind: "The branch is behind"
        case .unstable: "Checks are not green"
        case .noConflicts: "No conflicts"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .checking: "GitHub is still working it out. Reload in a moment."
        case .conflicts: "Resolve them with the base branch before merging."
        case .ready: "No conflicts with the base branch."
        case .blocked: "A required review or check is missing. There are no conflicts."
        case .behind: "No conflicts, but the base branch has moved on."
        case .unstable: "No conflicts, but some checks are failing or still running."
        case .noConflicts: "No conflicts with the base branch."
        }
    }

    var systemImage: String {
        switch self {
        case .checking: "hourglass"
        case .conflicts: "exclamationmark.triangle.fill"
        case .ready: "checkmark.circle.fill"
        case .blocked: "lock.fill"
        case .behind: "arrow.down.circle"
        case .unstable: "exclamationmark.circle.fill"
        case .noConflicts: "checkmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .conflicts, .blocked, .unstable: .caution
        case .ready: .added
        case .checking, .behind, .noConflicts: .secondary
        }
    }
}

/// Who reviews a pull request: who gave a verdict, who is still asked, and asking someone else.
/// Chips in a line under the header, or rows under a heading in the side column.
struct ReviewersBar: View {
    let store: PullRequestStore
    let pullRequest: PullRequest
    var asRows = false
    /// Brings an item of the conversation into view; used for the last review of Copilot.
    var show: (String) -> Void = { _ in }

    @ViewState private var isChoosingReviewer = false

    private var requested: [Owner] { pullRequest.requestedReviewers ?? [] }

    var body: some View {
        Group {
            if asRows {
                rows
            } else {
                // Wraps: four reviewers do not fit one line of a narrow window.
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    Text("Reviewers:").foregroundStyle(.secondary)
                    people { person, mark in chip(person) { mark } }
                    Button("Request review...") { isChoosingReviewer = true }
                        .popover(isPresented: $isChoosingReviewer, arrowEdge: .bottom) { picker }
                }
                .controlSize(.small)
            }
        }
        .disabled(store.sender.isSending)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Reviewers").sideTitle()
                Spacer()
                Button("Request review...", systemImage: "plus") { isChoosingReviewer = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Ask someone for a review")
                    .popover(isPresented: $isChoosingReviewer, arrowEdge: .bottom) { picker }
            }
            if store.verdicts.isEmpty, requested.isEmpty {
                Text("Nobody is asked yet.").font(.callout).foregroundStyle(.secondary)
            }
            // Every name on its own line with where it stands at the same place on the right.
            people { person, mark in
                HStack(spacing: 6) {
                    AvatarView(url: person.avatarUrl, size: 18)
                    Text(person.login).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    mark
                }
                .contentShape(Rectangle())
            }
        }
    }

    private var picker: some View {
        PersonPicker(store: store, excluded: Set(requested.map(\.login) + [pullRequest.user?.login].compactMap { $0 }),
                     action: { "Request review from \($0)" }) { login in
            isChoosingReviewer = false
            Task { await store.setReviewRequested(true, login: login) }
        }
    }

    /// Where everyone stands: who gave a verdict, then who was asked and has not answered.
    @ViewBuilder
    private func people(@ViewBuilder _ item: @escaping (Owner, ReviewerMark?) -> some View) -> some View {
        if store.offersCopilot, let copilot = store.copilot.value {
            // Asking spends the Copilot quota and writes to the pull request, so each item names what it asks for.
            Menu {
                Section(copilot.isRequested ? "Copilot is asked and has not answered yet" : "Ask Copilot for a review") {
                    ForEach(copilot.efforts, id: \.self) { effort in
                        let name = effort.rawValue.capitalized
                        Button(effort == copilot.defaultEffort ? "\(name) (default)" : name) {
                            Task { await store.requestCopilotReview(effort: effort) }
                        }
                    }
                    .disabled(copilot.isRequested)
                }
                if let last = store.lastCopilotReview {
                    Button("Show its last review") { show(last) }
                }
            } label: {
                item(Owner(login: "Copilot"), copilot.isRequested ? ReviewerMark(approved: nil) : nil)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize(horizontal: !asRows, vertical: true)
            .help(copilot.isRequested ? "Copilot was asked for a review" : "Ask Copilot for a review, and choose how deep it goes")
        } else if asRows, let error = store.copilot.error {
            Label("Copilot could not be read", systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.secondary)
                .help(ErrorText.describe(error))
        }
        ForEach(store.verdicts) { verdict in
            item(verdict.reviewer, ReviewerMark(approved: verdict.approved))
            .help(verdict.approved ? "\(verdict.reviewer.login) approved" : "\(verdict.reviewer.login) requested changes")
            .accessibilityLabel(verdict.approved ? "\(verdict.reviewer.login) approved" : "\(verdict.reviewer.login) requested changes")
        }
        ForEach(requested, id: \.login) { reviewer in
            // Taking a request back tells the person, so it is a menu item that says so, not a small cross.
            Menu {
                Button("Take back the review request from \(reviewer.login)") {
                    Task { await store.setReviewRequested(false, login: reviewer.login) }
                }
            } label: {
                item(reviewer, ReviewerMark(approved: nil))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: !asRows, vertical: true)
            .help("\(reviewer.login) was asked for a review. Click to take the request back.")
        }
    }

    private func chip(_ person: Owner, @ViewBuilder mark: () -> ReviewerMark?) -> some View {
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

/// Where a reviewer stands: approved, asked for changes, or still asked (nil).
struct ReviewerMark: View {
    let approved: Bool?

    var body: some View {
        switch approved {
        case true?: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.added)
        case false?: Image(systemName: "xmark.circle.fill").foregroundStyle(Color.removed)
        case nil: Image(systemName: "clock").foregroundStyle(.secondary)
        }
    }
}

/// Picks a person of the repository, to ask for a review or to assign. Either sends them a
/// notification, so each row names the action.
struct PersonPicker: View {
    let store: PullRequestStore
    /// People who are not offered: already asked or assigned, and the author for a review.
    let excluded: Set<String>
    /// What a row says for a login, for example "Request review from ann".
    let action: (String) -> String
    let pick: (String) -> Void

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
                    !excluded.contains(person.login)
                        && (typed.isEmpty || person.login.localizedCaseInsensitiveContains(typed))
                }
                FittingScroll(maxHeight: 260) {
                    ForEach(shown, id: \.login) { person in
                        row(person.login, avatar: person.avatarUrl)
                    }
                    // The list holds the first 100 people; anyone else can be asked by login.
                    if !typed.isEmpty, !shown.contains(where: { $0.login.caseInsensitiveCompare(typed) == .orderedSame }) {
                        row(typed, avatar: nil)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 300)
        .task { await store.loadReviewerCandidates() }
    }

    private func row(_ login: String, avatar: URL?) -> some View {
        Button {
            pick(login)
        } label: {
            HStack(spacing: 8) {
                AvatarView(url: avatar, size: 18)
                Text(verbatim: action(login))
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
