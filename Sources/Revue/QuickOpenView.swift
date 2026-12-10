import GitHubAPI
import RevueCore
import SwiftUI

/// Command-K: type a few letters of a repository, "#12" or "owner/name#12", press Return.
struct QuickOpenView: View {
    @ViewState private var store: QuickOpenStore
    @ViewState private var text = ""
    @ViewState private var highlighted = 0
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss
    private let open: (QuickOpenTarget) -> Void

    init(store: QuickOpenStore, open: @escaping (QuickOpenTarget) -> Void) {
        _store = ViewState(initialValue: store)
        self.open = open
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Repository, #12 or owner/name#12", text: $text)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFocused)
                    .onSubmit { choose(highlighted) }
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                if store.isSearching { ProgressView().controlSize(.small) }
            }
            .padding(14)
            Divider()
            results
        }
        // As tall as what was found: five results do not need a half-empty panel.
        .frame(width: 560)
        .onAppear { isFocused = true }
        .onExitCommand { dismiss() }
        .task(id: text) {
            highlighted = 0
            await store.update(text: text)
        }
    }

    @ViewBuilder
    private var results: some View {
        if store.targets.isEmpty, !store.isSearching, store.error == nil {
            ContentUnavailableView("Nothing found", systemImage: "magnifyingglass",
                                   description: Text("Repositories are searched by name in your account and your organizations."))
                .frame(height: 220)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(store.targets.enumerated()), id: \.element.id) { index, target in
                        row(target)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            // The colours of a selected row in any list of the system.
                            .foregroundStyle(index == highlighted ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.primary))
                            .background(index == highlighted ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                            .onTapGesture { choose(index) }
                            .onHover { if $0 { highlighted = index } }
                    }
                    if let error = store.error {
                        Label("The search on GitHub failed. \(ErrorText.describe(error))", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.secondary)
                            .padding(10)
                    }
                }
                .padding(8)
            }
            // A scroll view has no height of its own; this gives it the height of its rows, up to a limit.
            .frame(height: min(CGFloat(store.targets.count) * 46 + (store.error == nil ? 16 : 70), 360))
        }
    }

    @ViewBuilder
    private func row(_ target: QuickOpenTarget) -> some View {
        switch target {
        case .repository(let repository):
            RepositoryRow(repository: repository, showsOwner: true)
        case .pullRequest(let ref):
            Label {
                Text(verbatim: "Pull request #\(ref.number) in \(ref.repository)")
            } icon: {
                Image(systemName: "arrow.triangle.pull")
            }
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard !store.targets.isEmpty else { return .handled }
        highlighted = min(max(highlighted + step, 0), store.targets.count - 1)
        return .handled
    }

    private func choose(_ index: Int) {
        guard store.targets.indices.contains(index) else { return }
        open(store.targets[index])
        dismiss()
    }
}
