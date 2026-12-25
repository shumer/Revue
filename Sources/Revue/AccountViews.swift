import GitHubAPI
import RevueCore
import SwiftUI

struct AvatarView: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .foregroundStyle(.tertiary)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

extension TokenKind {
    var title: LocalizedStringKey {
        switch self {
        case .classic: "Classic token"
        case .fineGrained: "Fine-grained token"
        case .oauth: "OAuth token"
        case .unknown: "Token"
        }
    }
}

struct AccountOverviewView: View {
    let account: Account

    var body: some View {
        VStack(spacing: 12) {
            AvatarView(url: account.avatarURL, size: 72)
            Text(account.name ?? account.login)
                .font(.title2)
            Text("@\(account.login)")
                .foregroundStyle(.secondary)
            Text(account.tokenKind.title)
                .font(.callout)
                .foregroundStyle(.secondary)
            if account.apiBaseURL != GitHubClient.defaultBaseURL {
                Text(account.apiBaseURL.absoluteString)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AccountsSettingsView: View {
    @Environment(AccountStore.self) private var store
    @ViewState private var isAddingAccount = false
    @ViewState private var pendingRemoval: Account?
    @ViewState private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            List(store.accounts) { account in
                HStack(spacing: 10) {
                    AvatarView(url: account.avatarURL, size: 28)
                    VStack(alignment: .leading) {
                        Text(account.login)
                        Text(account.tokenKind.title)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove", role: .destructive) { pendingRemoval = account }
                }
                .padding(.vertical, 2)
            }
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
            Button("Add account") { isAddingAccount = true }
        }
        .padding()
        .frame(width: 460, height: 320)
        .sheet(isPresented: $isAddingAccount) {
            AddAccountView(isOnboarding: false)
        }
        .confirmationDialog(
            "Remove \(pendingRemoval?.login ?? "")?",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { account in
            Button("Remove account", role: .destructive) {
                do {
                    try store.remove(account.id)
                    errorMessage = nil
                } catch {
                    errorMessage = ErrorText.describe(error)
                }
            }
        } message: { _ in
            Text("The token is deleted from the Keychain. The token itself stays valid on GitHub.")
        }
    }
}

/// A failed load with a way to repeat it. Shared by every screen that fetches something.
struct ErrorStateView: View {
    let error: any Error
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Could not load", systemImage: "exclamationmark.triangle")
        } description: {
            Text(ErrorText.describe(error))
        } actions: {
            Button("Try again") { Task { await retry() } }
        }
    }
}
