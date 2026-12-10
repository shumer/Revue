import GitHubAPI
import RevueCore
import SwiftUI

struct RepositoryView: View {
    private enum Tab: Hashable { case code, commits, pullRequests }

    @ViewState private var browser: RepositoryBrowser
    @ViewState private var tab = Tab.code
    @Environment(\.openURL) private var openURL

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
                CommitsView(browser: browser)
            case .pullRequests:
                RepositoryPullRequestsView(repository: browser.repository, client: client)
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
                Button("Open on GitHub", systemImage: "safari") {
                    openURL(browser.webURL(for: tab == .code ? browser.selectedPath : nil))
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .help("Open on GitHub (Shift-Command-O)")
            }
        }
        .tabShortcuts([Tab.code, .commits, .pullRequests], selection: $tab)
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
        return List(tree.nodes, children: \.children, selection: selection) { node in
            Label(node.name, systemImage: icon(for: node))
                .lineLimit(1)
                .listRowSeparator(.hidden)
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
                        Text("Code").tag(Mode.code)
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

struct CommitsView: View {
    let browser: RepositoryBrowser

    var body: some View {
        List {
            ForEach(browser.commits) { CommitRow(commit: $0, repository: browser.repository.fullName) }
            if let error = browser.commitsState.error {
                ErrorStateView(error: error) { await browser.loadMoreCommits() }
            } else if browser.commitsState.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            } else if browser.hasMoreCommits {
                Button("Load more") { Task { await browser.loadMoreCommits() } }
                    .frame(maxWidth: .infinity)
            }
        }
        .task(id: browser.ref) {
            if browser.commits.isEmpty { await browser.loadMoreCommits() }
        }
    }
}
