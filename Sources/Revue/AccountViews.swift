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

enum ErrorText {
    static func describe(_ error: any Error) -> String {
        switch error {
        case GitHubError.unauthorized:
            "GitHub rejected this token. Check that it is copied in full and has not expired."
        case GitHubError.ssoRequired:
            "This token is not authorized for the organization's single sign-on."
        case GitHubError.rateLimited:
            "GitHub rate limit reached. Try again later."
        case GitHubError.http(status: 404, _):
            "GitHub says this does not exist. For a private repository that usually means the token has no access to it."
        case AccountStoreError.missingToken:
            "The token for this account is not in the Keychain. Add the account again."
        case GitHubError.http(status: 405, let message), GitHubError.http(status: 409, let message):
            // 405 is "not mergeable right now", 409 is "the branch changed since you looked".
            message.map { "GitHub refused to merge: \($0)" } ?? "GitHub refused to merge. Reload and check the pull request."
        case GitHubError.http(status: 422, let message):
            // 422 is how GitHub refuses a change it understood: approving your own pull request, no commits between branches.
            message.map { "GitHub refused this: \($0)" } ?? "GitHub refused this request."
        case let refusal as CopilotReviewRefusal:
            switch refusal.reason {
            case "NO_QUOTA_REMAINING": "Your Copilot code review quota is used up."
            case "REQUEST_CONFLICT": "Copilot is already asked to review this pull request."
            case "REPOSITORY_INELIGIBLE": "This repository does not get Copilot code reviews."
            case "APP_NOT_INSTALLED": "The Copilot code review app is not installed for this repository."
            case "ACTOR_INELIGIBLE": "Your account cannot ask Copilot for a code review."
            case "LICENSED_ORGANIZATION_UNAVAILABLE": "The organization that provides your Copilot licence is unavailable."
            default: "GitHub did not start a Copilot review\(refusal.reason.map { " (\($0))" } ?? "")."
            }
        case GitHubError.graphQL(let message):
            "GitHub refused this: \(message)"
        case GitHubError.http(let status, let message):
            message.map { "GitHub answered \(status): \($0)" } ?? "GitHub answered \(status)."
        case GitHubError.invalidResponse:
            "The server sent a response Revue could not read. Check the API address."
        case UpdateError.download(let status):
            status == 0 ? "The update could not be downloaded." : "The update could not be downloaded: GitHub answered \(status)."
        case UpdateError.unpack, UpdateError.noApplication:
            "The downloaded update could not be unpacked. Nothing was changed; try again."
        case UpdateError.wrongBundle(let expected):
            "The download is not Revue \(expected). Nothing was changed."
        case UpdateError.untrusted:
            "The download is not signed by the same developer as this copy. Nothing was changed."
        case UpdateError.replace(let reason):
            "The new version could not be put in place: \(reason) The previous copy is in the Trash if it is missing."
        case ClaudeReviewError.noFolder(let repository):
            "No local clone of \(repository) is chosen."
        case ClaudeReviewError.notARepository(let path):
            "\(path) is not a git clone with a remote. Forget it in Settings and choose the clone again."
        case ClaudeReviewError.wrongRepository(let expected, let origin):
            "That folder is a clone of \(origin), which is neither \(expected) nor a fork of it with the same name. "
                + "Choose another folder, or add \(expected) to that clone as a remote."
        case ClaudeReviewError.git(let command, let message):
            message.isEmpty ? "git \(command) failed." : "git \(command) failed: \(message)"
        case ClaudeAppError.notOpened:
            "The Claude app did not open. Install it, or start it once so that it registers its links."
        case let error as KeychainError:
            "Keychain refused the operation (code \(error.status))."
        default:
            error.localizedDescription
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
