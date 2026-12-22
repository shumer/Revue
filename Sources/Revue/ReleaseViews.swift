import AppKit
import GitHubAPI
import RevueCore
import SwiftUI
import UniformTypeIdentifiers

/// The "Releases" tab of a repository.
struct ReleasesView: View {
    @ViewState private var store: PagedStore<String, Release>
    @ViewState private var isCreating = false
    @ViewState private var opened: Release?
    private let repository: Repository
    private let branches: [String]
    private let client: GitHubClient

    init(repository: Repository, branches: [String], client: GitHubClient) {
        self.repository = repository
        self.branches = branches
        self.client = client
        _store = ViewState(initialValue: PagedStore(releasesOf: repository.fullName, client: client))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("New release...") { isCreating = true }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            PagedList(store: store, emptyText: "No releases yet.") { release in
                Button { opened = release } label: { row(release) }
                    .buttonStyle(.plain)
            }
        }
        .task { await store.load(repository.fullName) }
        .sheet(isPresented: $isCreating) {
            ReleaseSheet(repository: repository, branches: branches, editing: nil, client: client) { release in
                await store.reload()
                opened = release
            }
        }
        .navigationDestination(item: $opened) { release in
            ReleaseView(release: release, repository: repository, branches: branches, client: client) { await store.reload() }
        }
    }

    private func row(_ release: Release) -> some View {
        HStack(spacing: 12) {
            AvatarView(url: release.author?.avatarUrl, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(release.title).fontWeight(.medium).lineLimit(1)
                    if let build = release.build {
                        Image(systemName: build.systemImage)
                            .font(.callout)
                            .foregroundStyle(build.tint)
                            .help(Text("Workflows of this release: \(Text(build.title))"))
                    }
                    ReleaseBadges(release: release)
                }
                HStack(spacing: 6) {
                    Label(release.tagName, systemImage: "tag").labelStyle(.titleAndIcon)
                    if let author = release.author?.login {
                        Text(verbatim: "·")
                        Text(author)
                    }
                    if !release.assets.isEmpty {
                        Text(verbatim: "·")
                        Text(release.assets.count == 1 ? "1 file" : "\(release.assets.count) files")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 12)
            if let date = release.publishedAt ?? release.createdAt {
                RelativeDateText(date: date)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

extension Release {
    /// The name, or the tag for a release that has none.
    var title: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { name } else { tagName }
    }
}

/// What kind of release it is: the latest, a pre-release, a draft. A plain published release has no badge.
struct ReleaseBadges: View {
    let release: Release

    var body: some View {
        if release.draft { badge("Draft", .secondary) }
        if release.prerelease { badge("Pre-release", .caution) }
        if release.isLatest == true { badge("Latest", .added) }
    }

    private func badge(_ title: LocalizedStringKey, _ color: Color) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(color.opacity(0.6)))
    }
}

/// One release: its notes, its files and what can be done with it.
struct ReleaseView: View {
    @ViewState private var store: ReleaseStore
    @ViewState private var isEditing = false
    @ViewState private var isConfirmingPublish = false
    @ViewState private var isConfirmingDelete = false
    /// The file being fetched, for the spinner on its row.
    @ViewState private var downloading: ReleaseAsset?
    @Environment(\.dismiss) private var dismiss
    private let repository: Repository
    private let branches: [String]
    private let client: GitHubClient
    /// Called after the release changed or went away, so the list behind is read again.
    private let onChanged: () async -> Void

    init(release: Release, repository: Repository, branches: [String], client: GitHubClient, onChanged: @escaping () async -> Void) {
        self.repository = repository
        self.branches = branches
        self.client = client
        self.onChanged = onChanged
        _store = ViewState(initialValue: ReleaseStore(release: release, repository: repository.fullName, client: client))
    }

    var body: some View {
        let release = store.release
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header(release)
                actions(release)
                // What publishing set off: empty for a repository that builds nothing on a release.
                ChecksView(checks: store.checks, repository: store.repository) { await store.loadChecks() }
                Group {
                    if let notes = release.body, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        MarkdownText(text: notes)
                    } else {
                        Text("No description.").foregroundStyle(.secondary)
                    }
                }
                .section(isPlain: false)
                files(release)
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(release.tagName)
        .navigationSubtitle(repository.fullName)
        .toolbar {
            ToolbarItem { OpenOnGitHubButton(url: release.htmlUrl) }
        }
        .disabled(store.sender.isSending)
        .task {
            await store.loadChecks()
            // Running jobs are looked at again without a click, until this screen is left.
            await Polling.every(Polling.checksInterval) { await store.refreshRunningChecks() }
        }
        .refusalAlert(store.sender, isHeld: isEditing)
        .sheet(isPresented: $isEditing) {
            ReleaseSheet(repository: repository, branches: branches, editing: release, client: client) { changed in
                store.show(changed)
                await onChanged()
            }
        }
        .confirmationDialog("Publish \(release.title)?", isPresented: $isConfirmingPublish) {
            Button("Publish release") {
                Task {
                    await store.publish()
                    await onChanged()
                }
            }
        } message: {
            Text(ReleaseText.publishing)
        }
        .confirmationDialog("Delete the release \(release.title)?", isPresented: $isConfirmingDelete) {
            Button("Delete release", role: .destructive) {
                Task {
                    guard await store.delete() else { return }
                    await onChanged()
                    dismiss()
                }
            }
        } message: {
            Text("The release and its files are removed from GitHub and cannot be brought back. The tag \(release.tagName) stays.")
        }
    }

    private func header(_ release: Release) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(release.title).font(.title2).textSelection(.enabled)
                ReleaseBadges(release: release)
            }
            HStack(spacing: 6) {
                Label(release.tagName, systemImage: "tag").labelStyle(.titleAndIcon)
                if let target = release.targetCommitish {
                    Text(verbatim: "·")
                    Label(target, systemImage: "arrow.triangle.branch").labelStyle(.titleAndIcon)
                }
                if let author = release.author {
                    Text(verbatim: "·")
                    AvatarView(url: author.avatarUrl, size: 16)
                    Text(author.login)
                }
                if let date = release.publishedAt ?? release.createdAt {
                    Text(verbatim: "·")
                    RelativeDateText(date: date)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
    }

    private func actions(_ release: Release) -> some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            if release.draft {
                Button("Publish release", systemImage: "paperplane") { isConfirmingPublish = true }
                    .buttonStyle(ActionButtonStyle(tint: .added))
                    .help("Make this draft public")
            }
            Button("Edit...", systemImage: "pencil") { isEditing = true }
            Button("Attach file...", systemImage: "paperclip") { attach() }
                .help("Add a file to this release")
            Button("Delete release...", systemImage: "trash") { isConfirmingDelete = true }
            if store.sender.isSending, downloading == nil { ProgressView().controlSize(.small) }
        }
        .buttonStyle(ActionButtonStyle())
    }

    private func files(_ release: Release) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(release.assets.isEmpty ? "No files attached" : "Files").font(.headline).padding(.bottom, release.assets.isEmpty ? 0 : 6)
            ForEach(release.assets, id: \.name) { asset in
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox").foregroundStyle(.secondary)
                    Text(asset.name).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Text(asset.size.formatted(.byteCount(style: .file))).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    if downloading == asset {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Download", systemImage: "arrow.down.circle") { download(asset) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Save \(asset.name) to this Mac")
                    }
                }
                .padding(.vertical, 7)
            }
        }
        .section(isPlain: false)
    }

    /// Asks for a file and sends it. A file that cannot be read is said the same way as a refusal.
    private func attach() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.prompt = "Attach"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let data = try Data(contentsOf: url)
                let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                await store.attach(data, name: url.lastPathComponent, contentType: type)
                await onChanged()
            } catch {
                store.sender.error = error
            }
        }
    }

    /// Asks where the file goes before fetching it, so a cancelled panel costs no download.
    private func download(_ asset: ReleaseAsset) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = asset.name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        downloading = asset
        Task {
            defer { downloading = nil }
            guard let data = await store.data(of: asset) else { return }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                store.sender.error = error
            }
        }
    }
}

enum ReleaseText {
    /// What publishing does beyond this app, said before every publication.
    static var publishing: LocalizedStringKey { "Everyone who watches the repository is notified, and workflows that run on a release start. A tag that does not exist yet is created." }
}

/// The form of a new release, or of a change to one.
struct ReleaseSheet: View {
    @ViewState private var form: ReleaseFormStore
    @ViewState private var isConfirmingPublish = false
    /// Called with the release as GitHub now has it.
    private let onSaved: (Release) async -> Void
    @Environment(\.dismiss) private var dismiss

    init(repository: Repository, branches: [String], editing: Release?, client: GitHubClient, onSaved: @escaping (Release) async -> Void) {
        _form = ViewState(initialValue: ReleaseFormStore(repository: repository, branches: branches, editing: editing, client: client))
        self.onSaved = onSaved
    }

    /// True when saving makes public something that is not public yet.
    private var publishes: Bool { !form.isDraft && form.editing?.draft != false }

    private var saveTitle: LocalizedStringKey {
        if publishes { return "Publish release" }
        if form.editing == nil { return "Save draft" }
        return form.isDraft ? "Save draft" : "Save changes"
    }

    var body: some View {
        @Bindable var form = form
        let tags = form.tags.value ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text(form.editing == nil ? "New release" : "Edit release").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Tag").foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("v1.0.0", text: $form.tag)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            .disabled(form.editing != nil)
                        if form.editing == nil {
                            Menu("Existing tags") {
                                ForEach(tags, id: \.self) { name in Button(name) { form.tag = name } }
                            }
                            .fixedSize()
                            .disabled(tags.isEmpty)
                            .help(tags.count == 100 ? "Only the newest 100 tags are listed" : "Use a tag the repository already has")
                        }
                        tagNote
                    }
                }
                if form.editing == nil {
                    GridRow {
                        Text("Target").foregroundStyle(.secondary)
                        Picker("Target", selection: $form.target) {
                            ForEach(form.branches, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(!form.isNewTag)
                        .help("The branch a new tag is made from")
                    }
                }
                GridRow {
                    Text("Notes").foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("Generate release notes") { Task { await form.generateNotes() } }
                            .disabled(form.problem != nil || form.sender.isSending)
                            .help("GitHub writes the description from the pull requests merged since the previous release")
                        Text("since").foregroundStyle(.secondary)
                        Picker("Previous tag", selection: $form.previousTag) {
                            Text("the previous release").tag(String?.none)
                            ForEach(tags, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            TextField("Title", text: $form.title)
                .textFieldStyle(.roundedBorder)
            BorderedTextEditor(text: $form.body, label: "Description", minHeight: 200)
            HStack(spacing: 16) {
                Toggle("Pre-release", isOn: $form.isPrerelease)
                    .help("Mark it as not ready for production")
                Toggle("Save as draft", isOn: $form.isDraft)
                    .help("A draft is seen only by people who can write to the repository")
            }
            if let error = form.sender.error {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            } else if let problem = form.problem {
                Text(problem).font(.callout).foregroundStyle(.secondary)
            } else if let error = form.tags.error {
                Text("The tags could not be listed. \(ErrorText.describe(error))").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                if form.sender.isSending { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle) {
                    if publishes { isConfirmingPublish = true } else { save() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(form.problem != nil || form.sender.isSending)
            }
        }
        .padding(20)
        .frame(width: 640)
        .task { await form.loadTags() }
        .confirmationDialog("Publish the release \(form.tag)?", isPresented: $isConfirmingPublish) {
            Button("Publish release") { save() }
        } message: {
            Text(ReleaseText.publishing)
        }
    }

    /// Says what happens to the tag, which is the part of the form that is easy to get wrong.
    @ViewBuilder
    private var tagNote: some View {
        if form.editing == nil, form.problem == nil, form.tags.value != nil {
            Text(form.isNewTag ? "New tag, made from \(form.target) when the release is published." : "Existing tag.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func save() {
        Task {
            guard let release = await form.save() else { return }
            dismiss()
            await onSaved(release)
        }
    }
}
