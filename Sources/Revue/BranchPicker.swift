import GitHubAPI
import RevueCore
import SwiftUI

/// The one way to choose a branch: a button naming the chosen one, and a popover that searches the
/// branches on GitHub. A menu of the first hundred does not reach the rest of a large repository.
struct BranchPicker: View {
    let repository: Repository
    let client: GitHubClient
    let selection: String?
    let pick: (String) -> Void

    @ViewState private var isOpen = false

    var body: some View {
        Button {
            isOpen = true
        } label: {
            Label(selection ?? "Choose a branch", systemImage: "arrow.triangle.branch")
                .labelStyle(.titleAndIcon)
                // A long name must not make the form or the toolbar wider.
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(selection ?? "Branch")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            BranchList(repository: repository, selection: selection, client: client) { name in
                isOpen = false
                pick(name)
            }
        }
    }
}

private struct BranchList: View {
    let repository: Repository
    let selection: String?
    let pick: (String) -> Void

    @ViewState private var search: BranchSearch
    @ViewState private var filter = ""

    init(repository: Repository, selection: String?, client: GitHubClient, pick: @escaping (String) -> Void) {
        self.repository = repository
        self.selection = selection
        self.pick = pick
        _search = ViewState(initialValue: BranchSearch(client: client))
    }

    var body: some View {
        PickerList(filter: $filter, prompt: "Search branches", items: search.names) { names in
            ForEach(names, id: \.self) { name in
                PickerRow(isChosen: name == selection, action: { pick(name) }) {
                    // A long name wraps: the end of a branch name is what tells two of them apart.
                    Text(verbatim: name).multilineTextAlignment(.leading)
                }
            }
            if names.isEmpty {
                Text("No branches match").font(.callout).foregroundStyle(.secondary)
            }
        }
        .task(id: filter) { await search.update(repository: repository, text: filter) }
    }
}
