import GitHubAPI
import RevueCore
import SwiftUI

/// The rest of the side of a pull request, as on GitHub: assignees, labels, projects, milestone, linked
/// issues, notifications, participants, the lock and what maintainers may do. A change is sent at once.
struct PullRequestDetailsBar: View {
    private enum Choice { case assignee, label, milestone }

    let store: PullRequestStore
    let pullRequest: PullRequest

    @Environment(AccountStore.self) private var accounts
    @ViewState private var choosing: Choice?
    @ViewState private var isLocking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch store.details {
            case .idle, .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            case .failed(let error):
                Label("The details could not be loaded: \(ErrorText.describe(error))", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Color.caution)
                Button("Try again") { Task { await store.loadDetails() } }
                    .buttonStyle(.link)
            case .loaded(let details):
                assignees(details)
                Divider()
                labels(details)
                Divider()
                projects
                Divider()
                milestone(details)
                Divider()
                development(details)
                Divider()
                notifications(details)
                Divider()
                participants(details)
                Divider()
                access(details)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(store.sender.isSending)
        .confirmationDialog("Lock the conversation of #\(String(pullRequest.number))?", isPresented: $isLocking) {
            Button("Lock conversation") { Task { await store.setLocked(true) } }
        } message: {
            Text("Only people with write access to the repository will be able to comment. It can be unlocked again.")
        }
    }

    // MARK: Blocks

    private func assignees(_ details: PullRequestDetails) -> some View {
        block("Assignees") {
            gear(.assignee, help: "Assign someone") {
                PersonPicker(store: store, excluded: Set(details.assignees.map(\.login)), action: { "Assign \($0)" }) { login in
                    choosing = nil
                    Task { await store.setAssigned(true, login: login) }
                }
            }
        } content: {
            if details.assignees.isEmpty {
                HStack(spacing: 4) {
                    Text("No one").foregroundStyle(.secondary)
                    if let viewer = accounts.selected?.login {
                        Button("assign yourself") { Task { await store.setAssigned(true, login: viewer) } }
                            .buttonStyle(.link)
                    }
                }
                .font(.callout)
            }
            ForEach(details.assignees, id: \.login) { person in
                // Taking someone off tells them, so it is a menu item that says so, not a small cross.
                Menu {
                    Button("Remove \(person.login) from the assignees") {
                        Task { await store.setAssigned(false, login: person.login) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        AvatarView(url: person.avatarUrl, size: 18)
                        Text(person.login).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help("\(person.login) is assigned. Click to remove.")
            }
        }
    }

    private func labels(_ details: PullRequestDetails) -> some View {
        block("Labels") {
            gear(.label, help: "Choose labels") {
                LabelPicker(store: store, chosen: Set(details.labels.map(\.name)))
            }
        } content: {
            if details.labels.isEmpty {
                none
            } else {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(details.labels, id: \.name) { LabelChip(label: $0) }
                }
            }
        }
    }

    private var projects: some View {
        block("Projects") {
            switch store.projects {
            case .idle, .loading:
                ProgressView().controlSize(.small)
            case .failed(let error):
                // A classic token reads projects only with a scope of its own; say that instead of GitHub's sentence.
                let text = ErrorText.describe(error)
                Text(text.contains("read:project") ? "This token cannot read projects. A classic token needs the read:project scope." : text)
                    .font(.callout).foregroundStyle(.secondary)
            case .loaded(let titles):
                if titles.isEmpty { none }
                ForEach(titles, id: \.self) { Label($0, systemImage: "tablecells").font(.callout) }
            }
        }
    }

    private func milestone(_ details: PullRequestDetails) -> some View {
        block("Milestone") {
            gear(.milestone, help: "Choose a milestone") {
                MilestonePicker(store: store, current: details.milestone) { choosing = nil }
            }
        } content: {
            if let milestone = details.milestone {
                Label(milestone.title, systemImage: "signpost.right").font(.callout)
            } else {
                Text("No milestone").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func development(_ details: PullRequestDetails) -> some View {
        block("Development") {
            if details.closingIssues.isEmpty {
                Text("Merging closes no issue.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(details.closingIssues) { issue in
                // Issues are not shown in this app, so one opens on GitHub.
                Link(destination: issue.url) {
                    Label("#\(String(issue.number)) \(issue.title)", systemImage: issue.state == "OPEN" ? "circle.dotted" : "checkmark.circle")
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .font(.callout)
                .help("Merging this pull request closes the issue. Opens on GitHub.")
            }
        }
    }

    private func notifications(_ details: PullRequestDetails) -> some View {
        block("Notifications") {
            Button(details.isSubscribed ? "Unsubscribe" : "Subscribe", systemImage: details.isSubscribed ? "bell.slash" : "bell") {
                Task { await store.setSubscribed(!details.isSubscribed) }
            }
            .buttonStyle(ActionButtonStyle(isCompact: true, fillsWidth: true))
            .disabled(!details.canSubscribe)
            Text(details.isSubscribed ? "You get notifications about this pull request." : "You get no notifications about this pull request.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func participants(_ details: PullRequestDetails) -> some View {
        block(details.participants.count == 1 ? "1 participant" : "\(details.participants.count) participants") {
            FlowLayout(spacing: 4, lineSpacing: 4) {
                ForEach(details.participants, id: \.login) { person in
                    AvatarView(url: person.avatarUrl, size: 22)
                        .help(person.login)
                        .accessibilityLabel(person.login)
                }
            }
        }
    }

    /// Who may write here: the lock of the conversation, and what maintainers may do with a fork's branch.
    @ViewBuilder
    private func access(_ details: PullRequestDetails) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if details.isFromFork {
                if details.isOwn {
                    Toggle("Allow edits by maintainers", isOn: Binding(get: { details.maintainerCanModify }, set: { allowed in
                        Task { await store.setMaintainerCanModify(allowed) }
                    }))
                    .help("Lets the maintainers of the repository push to the branch of this pull request in your fork")
                } else {
                    Label(details.maintainerCanModify ? "Maintainers are allowed to edit this pull request." : "Maintainers are not allowed to edit this pull request.",
                          systemImage: details.maintainerCanModify ? "checkmark" : "xmark")
                        .foregroundStyle(.secondary)
                }
            }
            if details.isLocked {
                Button("Unlock conversation", systemImage: "lock.open") { Task { await store.setLocked(false) } }
                    .buttonStyle(.link)
            } else {
                Button("Lock conversation...", systemImage: "lock") { isLocking = true }
                    .buttonStyle(.link)
            }
        }
        .font(.callout)
    }

    // MARK: Parts

    private var none: some View {
        Text("None yet").font(.callout).foregroundStyle(.secondary)
    }

    private func block(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        block(title, accessory: { EmptyView() }, content: content)
    }

    private func block(_ title: LocalizedStringKey, @ViewBuilder accessory: () -> some View, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).sideTitle()
                Spacer()
                accessory()
            }
            content()
        }
    }

    /// The button of a block that opens its picker.
    private func gear(_ choice: Choice, help: LocalizedStringKey, @ViewBuilder picker: @escaping () -> some View) -> some View {
        Button(help, systemImage: "gearshape") { choosing = choice }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(help)
            .popover(isPresented: Binding(get: { choosing == choice }, set: { if !$0 { choosing = nil } }), arrowEdge: .bottom, content: picker)
    }
}

/// The labels of the repository with a filter. A click sets or clears one at once; the list stays open.
private struct LabelPicker: View {
    let store: PullRequestStore
    let chosen: Set<String>

    @ViewState private var filter = ""

    var body: some View {
        PickerList(filter: $filter, prompt: "Filter labels", items: store.repositoryLabels) { labels in
            let typed = filter.trimmingCharacters(in: .whitespaces)
            ForEach(labels.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }, id: \.name) { label in
                let isSet = chosen.contains(label.name)
                PickerRow(isChosen: isSet) {
                    Task { await store.setLabel(label.name, to: !isSet) }
                } label: {
                    LabelChip(label: label)
                }
                .help(isSet ? "Remove the label \(label.name)" : "Add the label \(label.name)")
            }
        }
        .disabled(store.sender.isSending)
        .task { await store.loadRepositoryLabels() }
    }
}

/// The open milestones of the repository, and "no milestone" when one is set.
private struct MilestonePicker: View {
    let store: PullRequestStore
    let current: Milestone?
    let done: () -> Void

    @ViewState private var filter = ""

    var body: some View {
        PickerList(filter: $filter, prompt: "Filter milestones", items: store.milestones) { milestones in
            let typed = filter.trimmingCharacters(in: .whitespaces)
            if current != nil {
                PickerRow(isChosen: false) { choose(nil) } label: { Text("No milestone").foregroundStyle(.secondary) }
            }
            ForEach(milestones.filter { typed.isEmpty || $0.title.localizedCaseInsensitiveContains(typed) }) { milestone in
                PickerRow(isChosen: milestone == current) { choose(milestone) } label: { Text(milestone.title) }
            }
            if milestones.isEmpty {
                Text("The repository has no open milestones.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .task { await store.loadMilestones() }
    }

    private func choose(_ milestone: Milestone?) {
        done()
        guard milestone != current else { return }
        Task { await store.setMilestone(milestone) }
    }
}

/// The frame of a picker in a popover: a filter, then the rows, or how loading them stands.
struct PickerList<Item: Sendable, Rows: View>: View {
    @Binding var filter: String
    let prompt: LocalizedStringKey
    let items: Loadable<[Item]>
    /// The size of a popover. A sheet brings its own padding and is wider.
    var width: CGFloat = 300
    var padding: CGFloat = 12
    @ViewBuilder let rows: ([Item]) -> Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(prompt, text: $filter)
                .textFieldStyle(.roundedBorder)
            switch items {
            case .idle, .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            case .failed(let error):
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.secondary)
            case .loaded(let items):
                FittingScroll(maxHeight: 260) { rows(items) }
            }
        }
        .padding(padding)
        .frame(width: width)
    }
}

/// A row of a picker: a check mark when it is the chosen one, and the whole row is the button.
struct PickerRow<Label: View>: View {
    let isChosen: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").opacity(isChosen ? 1 : 0)
                label()
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 3)
    }
}
