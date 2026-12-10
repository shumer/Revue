import Foundation
import GitHubAPI
import Synchronization
import Testing
@testable import RevueCore

final class MemoryVault: TokenVault {
    private let tokens = Mutex<[UUID: String]>([:])

    func token(for accountID: UUID) -> String? { tokens.withLock { $0[accountID] } }
    func store(_ token: String, for accountID: UUID) { tokens.withLock { $0[accountID] = token } }
    func removeToken(for accountID: UUID) { tokens.withLock { $0[accountID] = nil } }
}

@MainActor
struct AccountStoreTests {
    private let fileURL = FileManager.default.temporaryDirectory.appending(path: "revue-tests-\(UUID().uuidString)/accounts.json")
    private let vault = MemoryVault()
    private let baseURL = GitHubClient.defaultBaseURL

    private func makeStore() -> AccountStore {
        AccountStore(archive: AccountArchive(fileURL: fileURL), vault: vault)
    }

    private func report(_ login: String, kind: TokenKind = .classic) -> TokenReport {
        TokenReport(user: User(id: 1, login: login, name: nil, avatarUrl: nil), kind: kind, scopes: nil,
                    missingScopes: [], sso: .authorized, expiresAt: nil)
    }

    @Test func addsSelectsAndRestoresAccounts() throws {
        let store = makeStore()
        let first = try store.add(token: "  ghp_one\n", baseURL: baseURL, report: report("one"))
        let second = try store.add(token: "ghp_two", baseURL: baseURL, report: report("two"))
        #expect(store.selectedID == second.id)
        #expect(vault.token(for: first.id) == "ghp_one")

        store.select(first.id)
        let restored = makeStore()
        #expect(restored.accounts.map(\.login) == ["one", "two"])
        #expect(restored.selected?.login == "one")
    }

    @Test func tokenIsNotWrittenToTheAccountsFile() throws {
        try makeStore().add(token: "ghp_secret", baseURL: baseURL, report: report("one"))
        let contents = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(!contents.contains("ghp_secret"))
    }

    @Test func secondTokenForSameUserReplacesTheFirst() throws {
        let store = makeStore()
        let first = try store.add(token: "ghp_old", baseURL: baseURL, report: report("one"))
        let second = try store.add(token: "github_pat_new", baseURL: baseURL, report: report("one", kind: .fineGrained))
        #expect(first.id == second.id)
        #expect(store.accounts.count == 1)
        #expect(store.accounts.first?.tokenKind == .fineGrained)
        #expect(vault.token(for: first.id) == "github_pat_new")
    }

    @Test func removingAccountDeletesTokenAndMovesSelection() throws {
        let store = makeStore()
        let first = try store.add(token: "ghp_one", baseURL: baseURL, report: report("one"))
        let second = try store.add(token: "ghp_two", baseURL: baseURL, report: report("two"))
        try store.remove(second.id)
        #expect(vault.token(for: second.id) == nil)
        #expect(store.selectedID == first.id)
        #expect(throws: AccountStoreError.missingToken) { try store.client(for: second) }
    }
}
