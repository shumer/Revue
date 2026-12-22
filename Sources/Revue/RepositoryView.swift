import GitHubAPI
import RevueCore
import SwiftUI

struct RepositoryView: View {
    private enum Tab: Hashable { case code, commits, pullRequests, releases }

    @ViewState private var browser: RepositoryBrowser
    @ViewState private var tab = Tab.code
    /// Bumped by Reload, so the lists of the other tabs are read again.
    @ViewState private var reloadSignal = 0

    private let repositoryList: RepositoryListStore
    private let client: GitHubClient
    /// Changes when the owner asks for the starting state of this screen: the Code tab.
    private let homeSignal: Int

    init(repository: Repository, client: GitHubClient, repositoryList: RepositoryListStore, homeSignal: Int = 0) {
        self.homeSignal = homeSignal
        self.repositoryList = repositoryList
        self.client = client
        _browser = ViewState(initialValue: RepositoryBrowser(repository: repository, client: client))
    }

    var body: some View {
        content
            .onChange(of: homeSignal) { tab = .code }
    }

    private var content: some View {
        Group {
            switch tab {
            case .code:
                CodeTabView(browser: browser, client: client)
            case .commits:
                CommitsView(repository: browser.repository, ref: browser.ref, client: client)
                    .id("\(browser.ref)#\(reloadSignal)")
            case .pullRequests:
                RepositoryPullRequestsView(repository: browser.repository, client: client)
                    .id(reloadSignal)
            case .releases:
                ReleasesView(repository: browser.repository, branches: browser.branches.map(\.name), client: client)
                    .id(reloadSignal)
            }
        }
        .navigationTitle(browser.repository.name)
        .navigationSubtitle(browser.repository.owner.login)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    Text("Code").tag(Tab.code)
                    Text("Commits").tag(Tab.commits)
                    Text("Pull requests").tag(Tab.pullRequests)
                    Text("Releases").tag(Tab.releases)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItem {
                StarButton(repository: browser.repository, repositoryList: repositoryList)
            }
            ToolbarItem {
                branchMenu
            }
            ToolbarItem {
                ReloadButton {
                    reloadSignal += 1
                    if tab == .code { await browser.loadTree() }
                }
            }
            ToolbarItem { OpenOnGitHubButton(url: browser.webURL(for: tab == .code ? browser.selectedPath : nil)) }
        }
        .tabShortcuts([Tab.code, .commits, .pullRequests, .releases], selection: $tab)
        .task { await browser.loadTree() }
        .task { await browser.loadBranches() }
    }

    private var branchMenu: some View {
        Menu {
            ForEach(browser.branches, id: \.name) { branch in
                Button {
                    Task { await browser.select(ref: branch.name) }
                } label: {
                    if branch.name == browser.ref {
                        Label(branch.name, systemImage: "checkmark")
                    } else {
                        Text(branch.name)
                    }
                }
            }
        } label: {
            Label(browser.ref, systemImage: "arrow.triangle.branch")
                .labelStyle(.titleAndIcon)
        }
        .help("Branch")
        .disabled(browser.branches.isEmpty)
    }
}

struct CodeTabView: View {
    let browser: RepositoryBrowser
    let client: GitHubClient
    @ViewState private var filter = ""

    var body: some View {
        switch browser.tree {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ErrorStateView(error: error) { await browser.loadTree() }
        case .loaded(let tree):
            HSplitView {
                fileList(tree)
                    .frame(minWidth: 240, idealWidth: 260, maxWidth: 460)
                FileContentView(browser: browser, client: client)
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    // Without the priority the split view hands the file list its maximum width.
                    .layoutPriority(1)
            }
        }
    }

    private func fileList(_ tree: RepositoryBrowser.Tree) -> some View {
        let selection = Binding<String?>(get: { browser.selectedPath }, set: { path in Task { await browser.select(path: path) } })
        let found = FileTree.files(matching: filter, in: tree.nodes)
        return Group {
            if filter.trimmingCharacters(in: .whitespaces).isEmpty {
                List(tree.nodes, children: \.children, selection: selection) { node in
                    Label {
                        Text(node.name)
                    } icon: {
                        // Folders keep the accent; files are quiet, so the colour still marks something.
                        Image(systemName: icon(for: node))
                            .foregroundStyle(node.kind == .directory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                    .lineLimit(1)
                    .listRowSeparator(.hidden)
                }
            } else if found.isEmpty {
                ContentUnavailableView("No file matches", systemImage: "doc.text.magnifyingglass")
                    // Fills the pane like the lists do; on its own it is as tall as its text and the split view shrinks to it.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // A flat list while a name is typed: the tree is already here, nothing is asked of GitHub.
                List(found, selection: selection) { node in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(node.name).lineLimit(1)
                        Text((node.path as NSString).deletingLastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .help(node.path)
                    .listRowSeparator(.hidden)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            TextField("Filter files", text: $filter, prompt: Text("Filter files by name"))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .padding(8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if tree.isTruncated {
                Text("This repository is too large to list in full. Some files are missing here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
    }

    private func icon(for node: FileNode) -> String {
        switch node.kind {
        case .directory: "folder"
        case .submodule: "shippingbox"
        case .file: "doc.text"
        }
    }
}

struct FileContentView: View {
    @Environment(SettingsStore.self) private var settings
    private enum Mode: Hashable { case code, blame, history }

    let browser: RepositoryBrowser
    let client: GitHubClient
    @ViewState private var mode = Mode.code

    var body: some View {
        VStack(spacing: 0) {
            if let path = browser.selectedPath {
                HStack(spacing: 12) {
                    Text(path)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Picker("View", selection: $mode) {
                        // Not "Code": that is the name of the tab this is inside.
                        Text("Source").tag(Mode.code)
                        // Blame is per line, so it exists only for text.
                        if isText { Text("Blame").tag(Mode.blame) }
                        Text("History").tag(Mode.history)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                Divider()
            }
            Group {
                switch shownMode {
                case .code: content
                case .blame: BlameView(browser: browser)
                case .history:
                    if let path = browser.selectedPath {
                        FileHistoryView(repository: browser.repository, query: FileHistoryQuery(ref: browser.ref, path: path), client: client)
                            .id(path + "@" + browser.ref)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var isText: Bool {
        if case .text? = browser.file.value { true } else { false }
    }

    /// Blame falls back to the code when the open file has no lines to blame.
    private var shownMode: Mode {
        mode == .blame && !isText ? .code : mode
    }

    @ViewBuilder
    private var content: some View {
        switch browser.file {
        case .idle:
            ContentUnavailableView("Select a file", systemImage: "doc.text")
        case .loading:
            ProgressView()
        case .failed(let error):
            ErrorStateView(error: error) { await browser.select(path: browser.selectedPath) }
        case .loaded(.text(let text)):
            // The reader pins the code view to the pane; on its own it grows with the longest line and gets clipped.
            GeometryReader { geometry in
                CodeTextView(text: text, language: browser.selectedPath.flatMap(CodeLanguage.name(forPath:)), font: settings.codeFont)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        case .loaded(.image(let data)):
            if let image = NSImage(data: data) {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .padding()
                }
            } else {
                notShown("This image could not be decoded.")
            }
        case .loaded(.binary):
            notShown("This is a binary file.")
        case .loaded(.tooLarge(let size)):
            notShown("This file is \(size.formatted(.byteCount(style: .file))), too large to show here.")
        }
    }

    private func notShown(_ reason: String) -> some View {
        ContentUnavailableView {
            Label("Not shown", systemImage: "doc")
        } description: {
            Text(reason)
        } actions: {
            Link("Open on GitHub", destination: browser.webURL(for: browser.selectedPath))
        }
    }
}

/// The commits of one branch, paged the same way as the history of a file.
struct CommitsView: View {
    @ViewState private var store: PagedStore<FileHistoryQuery, CommitSummary>
    private let repository: String

    init(repository: Repository, ref: String, client: GitHubClient) {
        self.repository = repository.fullName
        _store = ViewState(initialValue: PagedStore(repository: repository, query: FileHistoryQuery(ref: ref), client: client))
    }

    var body: some View {
        PagedList(store: store, emptyText: "No commits on this branch.") { commit in
            CommitRow(commit: commit, repository: repository)
        }
        .task { await store.reload() }
    }
}
