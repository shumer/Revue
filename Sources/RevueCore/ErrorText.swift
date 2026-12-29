import Foundation
import GitHubAPI

/// The one place that turns an error into text for the person: what happened and what to do.
/// In the core so that the Mac app and the iPhone app say the same thing.
public enum ErrorText {
    public static func describe(_ error: any Error) -> String {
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
        #if os(macOS)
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
        case ClaudeReviewError.notASession:
            "That is not the link of a Claude session. It starts with claude://claude.ai/epitaxy/."
        case ClaudeSessionsError.unreadable:
            "The sessions of the Claude app could not be read. Paste the link of the session instead."
        #endif
        case let error as KeychainError:
            "Keychain refused the operation (code \(error.status))."
        case is DecodingError:
            // Without the details of the error: they quote what was received, which is not for the screen.
            "Revue could not read what it received: the data is not in the form it expects. "
                + "Try again. If it keeps happening, update Revue."
        default:
            error.localizedDescription
        }
    }
}
