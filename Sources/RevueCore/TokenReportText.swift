import Foundation
import GitHubAPI

/// What the "Add account" screen says about a token, the same on the Mac and on the iPhone.
extension TokenReport {
    /// What the person should know before saving the token: missing scopes, single sign-on, the limits of a fine-grained token.
    public var warnings: [String] {
        var result: [String] = []
        if !missingScopes.isEmpty {
            result.append("Missing scopes: \(missingScopes.joined(separator: ", ")). Some features will not work.")
        }
        switch sso {
        case .authorized:
            break
        case .partial(let count):
            result.append("Not authorized for single sign-on in \(count) organization(s). Their repositories stay hidden until you authorize the token on GitHub.")
        case .required:
            result.append("Single sign-on authorization is required. Authorize the token for the organization on GitHub.")
        }
        if kind == .fineGrained {
            result.append("A fine-grained token only sees the repositories and permissions selected when it was created.")
        }
        return result
    }

    /// The API address as typed, or nil when it is not an https URL with a host: a token is never sent in the clear.
    public static func apiAddress(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), url.scheme == "https", url.host() != nil else { return nil }
        return url
    }
}
