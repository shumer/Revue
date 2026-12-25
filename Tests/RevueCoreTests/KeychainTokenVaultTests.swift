import Foundation
import Security
import Testing
@testable import RevueCore

/// What is handed to the Keychain, without touching the Keychain.
@Suite struct KeychainTokenVaultTests {
    private let account = UUID()
    private let data = Data("token".utf8)

    private func keys(_ attributes: [CFString: Any]) -> Set<String> {
        Set(attributes.keys.map { $0 as String })
    }

    @Test func theMacSavesATokenWithExactlyWhatItAlwaysDid() {
        let item = KeychainTokenVault().newItem(account, data: data)
        #expect(keys(item) == [kSecClass, kSecAttrService, kSecAttrAccount, kSecValueData, kSecAttrLabel].reduce(into: Set<String>()) { $0.insert($1 as String) })
        #expect(item[kSecAttrService] as? String == "com.shumer.Revue.token")
        #expect(item[kSecAttrAccount] as? String == account.uuidString)
        #expect(item[kSecAttrLabel] as? String == "Revue GitHub token")
        #expect(item[kSecValueData] as? Data == data)
    }

    @Test func theIPhoneKeepsATokenOnTheDevice() {
        let item = KeychainTokenVault(accessibility: .afterFirstUnlockThisDeviceOnly).newItem(account, data: data)
        #expect(item[kSecAttrAccessible] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        // Nothing else differs from what the Mac saves.
        var rest = item
        rest[kSecAttrAccessible] = nil
        #expect(keys(rest) == keys(KeychainTokenVault().newItem(account, data: data)))
    }

    @Test func aTokenIsFoundHoweverItWasSaved() {
        let plain = KeychainTokenVault().query(account)
        let onDevice = KeychainTokenVault(accessibility: .afterFirstUnlockThisDeviceOnly).query(account)
        #expect(keys(plain) == keys(onDevice))
        #expect(keys(plain) == [kSecClass as String, kSecAttrService as String, kSecAttrAccount as String])
    }
}
