import RevueCore
import SwiftUI

enum SidebarItem: Hashable {
    case reviewQueue
    case myPullRequests

    var title: LocalizedStringKey {
        switch self {
        case .reviewQueue: "Waiting for review"
        case .myPullRequests: "My pull requests"
        }
    }

    var systemImage: String {
        switch self {
        case .reviewQueue: "eye"
        case .myPullRequests: "arrow.triangle.pull"
        }
    }
}

struct RootView: View {
    @Environment(AccountStore.self) private var store
    @ViewState private var selection: SidebarItem?
    @ViewState private var isAddingAccount = false

    var body: some View {
        Group {
            if store.accounts.isEmpty {
                AddAccountView(isOnboarding: true)
            } else {
                NavigationSplitView {
                    SidebarView(selection: $selection, isAddingAccount: $isAddingAccount)
                        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
                } detail: {
                    detail
                }
            }
        }
        .sheet(isPresented: $isAddingAccount) {
            AddAccountView(isOnboarding: false)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let selection {
            ContentUnavailableView(selection.title, systemImage: selection.systemImage,
                                   description: Text("Pull request lists are not built yet."))
        } else if let account = store.selected {
            AccountOverviewView(account: account)
        }
    }
}

struct SidebarView: View {
    @Environment(AccountStore.self) private var store
    @Binding var selection: SidebarItem?
    @Binding var isAddingAccount: Bool

    var body: some View {
        List(selection: $selection) {
            Section("Work") {
                ForEach([SidebarItem.reviewQueue, .myPullRequests], id: \.self) { item in
                    Label(item.title, systemImage: item.systemImage)
                }
            }
            Section("Repositories") {
                Text("Repository list is not built yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            accountMenu
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
    }

    private var accountMenu: some View {
        Menu {
            ForEach(store.accounts) { account in
                Button {
                    store.select(account.id)
                    selection = nil
                } label: {
                    if account.id == store.selectedID {
                        Label(account.login, systemImage: "checkmark")
                    } else {
                        Text(account.login)
                    }
                }
            }
            Divider()
            Button("Add account") { isAddingAccount = true }
            SettingsLink { Text("Manage accounts") }
        } label: {
            HStack(spacing: 8) {
                AvatarView(url: store.selected?.avatarURL, size: 22)
                Text(store.selected?.login ?? "")
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}
