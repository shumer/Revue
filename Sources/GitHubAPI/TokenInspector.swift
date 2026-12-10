import Foundation

public struct User: Codable, Equatable, Sendable {
    public let id: Int
    public let login: String
    public let name: String?
    public let avatarUrl: URL?

    public init(id: Int, login: String, name: String?, avatarUrl: URL?) {
        self.id = id
        self.login = login
        self.name = name
        self.avatarUrl = avatarUrl
    }
}

public enum TokenKind: String, Codable, Sendable {
    case classic, fineGrained, oauth, unknown

    public init(token: String) {
        if token.hasPrefix("github_pat_") {
            self = .fineGrained
        } else if token.hasPrefix("ghp_") {
            self = .classic
        } else if token.hasPrefix("gho_") {
            self = .oauth
        } else {
            self = .unknown
        }
    }
}

public enum SSOStatus: Equatable, Sendable {
    case authorized
    /// Some organizations are hidden until the token is authorized for them.
    case partial(organizationCount: Int)
    case required(authorizationURL: URL?)
}

/// What the app learned about a token before saving it.
public struct TokenReport: Equatable, Sendable {
    public let user: User
    public let kind: TokenKind
    /// Granted scopes. Nil for fine-grained tokens, which do not report scopes.
    public let scopes: [String]?
    public let missingScopes: [String]
    public let sso: SSOStatus
    public let expiresAt: Date?

    public init(user: User, kind: TokenKind, scopes: [String]?, missingScopes: [String], sso: SSOStatus, expiresAt: Date?) {
        self.user = user
        self.kind = kind
        self.scopes = scopes
        self.missingScopes = missingScopes
        self.sso = sso
        self.expiresAt = expiresAt
    }
}

public enum TokenInspector {
    public static func inspect(token: String, client: GitHubClient) async throws -> TokenReport {
        let user: GitHubResponse<User> = try await client.get("user")
        let scopes = user.headers["X-OAuth-Scopes"].map(parseScopes)
        return TokenReport(
            user: user.value,
            kind: TokenKind(token: token),
            scopes: scopes,
            missingScopes: scopes.map(missingScopes(granted:)) ?? [],
            sso: await ssoStatus(client: client),
            expiresAt: user.headers["GitHub-Authentication-Token-Expiration"].flatMap(parseExpiration)
        )
    }

    static func parseScopes(_ header: String) -> [String] {
        header.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Scopes a classic token needs for repositories, pull requests and organization lists.
    static func missingScopes(granted: [String]) -> [String] {
        var missing: [String] = []
        if !granted.contains("repo") { missing.append("repo") }
        if !granted.contains(where: { ["read:org", "write:org", "admin:org"].contains($0) }) { missing.append("read:org") }
        return missing
    }

    static func parseExpiration(_ header: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss zzz", "yyyy-MM-dd HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: header) { return date }
        }
        return nil
    }

    private struct Organization: Decodable, Sendable { let login: String }

    private static func ssoStatus(client: GitHubClient) async -> SSOStatus {
        do {
            let organizations: GitHubResponse<[Organization]> = try await client.get(
                "user/orgs", query: [URLQueryItem(name: "per_page", value: "1")])
            if case .partialResults(let count) = SSOHeader(organizations.headers["X-GitHub-SSO"]) {
                return .partial(organizationCount: count)
            }
            return .authorized
        } catch GitHubError.ssoRequired(let url) {
            return .required(authorizationURL: url)
        } catch {
            // A fine-grained token may not be allowed to list organizations at all.
            return .authorized
        }
    }
}
