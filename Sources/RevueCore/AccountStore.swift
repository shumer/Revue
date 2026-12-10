import Foundation
import GitHubAPI
import Observation

public struct Account: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var login: String
    public var name: String?
    public var avatarURL: URL?
    public var apiBaseURL: URL
    public var tokenKind: TokenKind

    public init(id: UUID = UUID(), login: String, name: String?, avatarURL: URL?, apiBaseURL: URL, tokenKind: TokenKind) {
        self.id = id
        self.login = login
        self.name = name
        self.avatarURL = avatarURL
        self.apiBaseURL = apiBaseURL
        self.tokenKind = tokenKind
    }
}

/// Persists the account list and the current selection as a JSON file.
public struct AccountArchive: Sendable {
    public struct Snapshot: Codable, Equatable, Sendable {
        public var accounts: [Account] = []
        public var selectedID: UUID?

        public init(accounts: [Account] = [], selectedID: UUID? = nil) {
            self.accounts = accounts
            self.selectedID = selectedID
        }
    }

    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static var standard: AccountArchive {
        AccountArchive(fileURL: URL.applicationSupportDirectory.appending(path: "Revue/accounts.json"))
    }

    public func load() throws -> Snapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return Snapshot() }
        return try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fileURL))
    }

    public func save(_ snapshot: Snapshot) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }
}

public enum AccountStoreError: Error, Equatable {
    case missingToken
}

@MainActor
@Observable
public final class AccountStore {
    public typealias ClientFactory = @Sendable (_ baseURL: URL, _ token: String) -> GitHubClient

    public private(set) var accounts: [Account] = []
    public private(set) var selectedID: UUID?
    /// Set when the saved account list could not be read at launch.
    public private(set) var loadError: String?

    private let archive: AccountArchive
    private let vault: any TokenVault
    private let makeClient: ClientFactory

    public init(
        archive: AccountArchive = .standard,
        vault: any TokenVault = KeychainTokenVault(),
        makeClient: @escaping ClientFactory = { GitHubClient(baseURL: $0, token: $1) }
    ) {
        self.archive = archive
        self.vault = vault
        self.makeClient = makeClient
        do {
            let snapshot = try archive.load()
            accounts = snapshot.accounts
            selectedID = snapshot.selectedID ?? snapshot.accounts.first?.id
        } catch {
            loadError = error.localizedDescription
        }
    }

    public var selected: Account? {
        accounts.first { $0.id == selectedID }
    }

    public func inspect(token: String, baseURL: URL) async throws -> TokenReport {
        let token = Self.normalized(token)
        return try await TokenInspector.inspect(token: token, client: makeClient(baseURL, token))
    }

    /// Saves an inspected token. A second token for the same user and host replaces the first.
    @discardableResult
    public func add(token: String, baseURL: URL, report: TokenReport) throws -> Account {
        let existing = accounts.firstIndex { $0.login == report.user.login && $0.apiBaseURL == baseURL }
        var account = existing.map { accounts[$0] }
            ?? Account(login: report.user.login, name: nil, avatarURL: nil, apiBaseURL: baseURL, tokenKind: report.kind)
        account.name = report.user.name
        account.avatarURL = report.user.avatarUrl
        account.tokenKind = report.kind

        try vault.store(Self.normalized(token), for: account.id)
        if let existing { accounts[existing] = account } else { accounts.append(account) }
        selectedID = account.id
        try persist()
        return account
    }

    public func remove(_ id: UUID) throws {
        try vault.removeToken(for: id)
        accounts.removeAll { $0.id == id }
        if selectedID == id { selectedID = accounts.first?.id }
        try persist()
    }

    public func select(_ id: UUID) {
        guard id != selectedID, accounts.contains(where: { $0.id == id }) else { return }
        selectedID = id
        try? persist()
    }

    public func client(for account: Account) throws -> GitHubClient {
        guard let token = try vault.token(for: account.id) else { throw AccountStoreError.missingToken }
        return makeClient(account.apiBaseURL, token)
    }

    private func persist() throws {
        try archive.save(.init(accounts: accounts, selectedID: selectedID))
    }

    private static func normalized(_ token: String) -> String {
        token.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
