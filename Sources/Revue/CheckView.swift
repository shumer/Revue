import GitHubAPI
import RevueCore
import SwiftUI

/// One check of a commit, inside the app: how it ended, the problems it points at, and for a GitHub
/// Actions job its steps and its log. Read only.
struct CheckView: View {
    @ViewState private var store: CheckStore
    @ViewState private var isConfirmingCancel = false
    @Environment(SettingsStore.self) private var settings
    @Environment(\.openURL) private var openURL

    init(ref: CheckRef, client: GitHubClient) {
        _store = ViewState(initialValue: CheckStore(ref: ref, client: client))
    }

    var body: some View {
        Group {
            switch store.run {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                ErrorStateView(error: error) { await store.load() }
            case .loaded(let run):
                VStack(alignment: .leading, spacing: 0) {
                    header(run)
                    Divider()
                    if store.ref.isActionsJob {
                        HStack(spacing: 0) {
                            sidebar.frame(width: 320)
                            Divider()
                            log
                        }
                    } else {
                        report(run)
                    }
                }
            }
        }
        .navigationTitle(store.run.value?.name ?? "Check")
        .navigationSubtitle(store.ref.repository)
        .toolbar {
            if store.canRerun {
                ToolbarItem {
                    Button("Re-run job", systemImage: "arrow.trianglehead.2.clockwise") { Task { await store.rerun() } }
                        .labelStyle(.titleAndIcon)
                        .disabled(store.sender.isSending)
                        .help("Start this job again on GitHub Actions")
                }
            }
            if store.canCancel {
                ToolbarItem {
                    Button("Cancel run...", systemImage: "stop.circle") { isConfirmingCancel = true }
                        .labelStyle(.titleAndIcon)
                        .disabled(store.sender.isSending)
                        .help("Stop the workflow run this job belongs to")
                }
            }
            ToolbarItem {
                Button("Reload", systemImage: "arrow.clockwise") { Task { await store.load() } }
                    .keyboardShortcut("r")
                    .help("Reload (Command-R)")
            }
            ToolbarItem {
                Button("Open on GitHub", systemImage: "safari") {
                    if let url = store.run.value?.htmlUrl { openURL(url) }
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .help("Open on GitHub (Shift-Command-O)")
            }
        }
        .confirmationDialog("Cancel this workflow run?", isPresented: $isConfirmingCancel) {
            Button("Cancel run", role: .destructive) { Task { await store.cancel() } }
            Button("Keep running", role: .cancel) {}
        } message: {
            Text("Every job of the run stops, not only this one. A cancelled run can be started again later.")
        }
        .refusalAlert(store.sender)
        .task {
            await store.load()
            // A running job is looked at again without a click, until this screen is left.
            await Polling.every(Polling.checksInterval) { await store.refreshIfRunning() }
        }
    }

    private func header(_ run: CheckRunDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(run.name).font(.title2).textSelection(.enabled)
            HStack(spacing: 10) {
                Label(run.state.title, systemImage: run.state.systemImage).foregroundStyle(run.state.tint)
                if let app = run.app?.name { Text(app).foregroundStyle(.secondary) }
                if let duration = Self.duration(from: run.startedAt, to: run.completedAt) {
                    Text("took \(duration)").foregroundStyle(.secondary)
                }
                if let started = run.startedAt {
                    Text(started.formatted(.relative(presentation: .named))).foregroundStyle(.secondary)
                        .help(started.formatted(date: .abbreviated, time: .shortened))
                }
            }
            .font(.callout)
            if store.restartedElsewhere {
                Label("The job was started again. Its new attempt is not listed yet; go back to the pull request to open it.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    /// Errors first, then the steps: what failed is the reason this screen was opened.
    private var sidebar: some View {
        List {
            if !store.errors.isEmpty {
                Section("Errors") {
                    ForEach(store.errors, id: \.self) { error in
                        Label(error, systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                }
            }
            annotationsSection
            Section("Steps") {
                switch store.steps {
                case .idle, .loading:
                    ProgressView().controlSize(.small)
                case .failed(let error):
                    Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
                case .loaded(let steps):
                    if steps.isEmpty { Text("The job has not started yet.").foregroundStyle(.secondary) }
                    ForEach(steps) { step in
                        HStack(spacing: 8) {
                            Image(systemName: step.state.systemImage)
                                .foregroundStyle(step.state.tint)
                                .accessibilityLabel(step.state.title)
                            Text(step.name).lineLimit(2)
                            Spacer()
                            if let duration = Self.duration(from: step.startedAt, to: step.completedAt) {
                                Text(duration).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .font(.callout)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var annotationsSection: some View {
        switch store.annotations {
        case .idle, .loading:
            EmptyView()
        case .failed(let error):
            Section("Annotations") {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            }
        case .loaded(let annotations):
            if !annotations.isEmpty {
                Section("Annotations") {
                    ForEach(Array(annotations.enumerated()), id: \.offset) { _, annotation in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(annotation.message ?? annotation.title ?? "").textSelection(.enabled)
                            Text(verbatim: annotation.startLine.map { "\(annotation.path):\($0)" } ?? annotation.path)
                                .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var log: some View {
        switch store.log {
        case .idle where store.isRunning:
            ContentUnavailableView("The job is running", systemImage: "clock",
                                   description: Text("GitHub gives out the log when the job finishes. The steps on the left update by themselves."))
        case .idle, .loading:
            ProgressView("Loading the log").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ContentUnavailableView {
                Label("The log could not be loaded", systemImage: "doc.text")
            } description: {
                // 404 and 410 are how GitHub says that it no longer keeps the log.
                switch error {
                case GitHubError.http(status: 404, _), GitHubError.http(status: 410, _):
                    Text("GitHub no longer keeps the log of this job, or the token may not read Actions.")
                default:
                    Text(ErrorText.describe(error))
                }
            } actions: {
                Button("Try again") { Task { await store.loadLog() } }
            }
        case .loaded(let log):
            VStack(alignment: .leading, spacing: 0) {
                if log.isTruncated {
                    Text("The log is long; only its end is shown. Open on GitHub for all of it.")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(8)
                    Divider()
                }
                if log.text.isEmpty {
                    ContentUnavailableView("The log is empty", systemImage: "doc.text")
                } else {
                    CodeTextView(text: log.text, language: nil, font: settings.codeFont)
                }
            }
        }
    }

    /// A check of another app: what it wrote about itself, and the problems it points at.
    private func report(_ run: CheckRunDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let title = run.output?.title, !title.isEmpty { Text(title).font(.headline) }
                let text = [run.output?.summary, run.output?.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
                if text.isEmpty {
                    Text("This check reported no details. Open it on GitHub to see its page.").foregroundStyle(.secondary)
                } else {
                    MarkdownText(text: text)
                }
                if let annotations = store.annotations.value, !annotations.isEmpty {
                    Divider()
                    ForEach(Array(annotations.enumerated()), id: \.offset) { _, annotation in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(annotation.message ?? annotation.title ?? "").textSelection(.enabled)
                            Text(verbatim: annotation.startLine.map { "\(annotation.path):\($0)" } ?? annotation.path)
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// "1m 12s". Nil while the thing is running or never ran.
    private static func duration(from start: Date?, to end: Date?) -> String? {
        guard let start, let end, end >= start else { return nil }
        return Duration.seconds(end.timeIntervalSince(start).rounded())
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}
