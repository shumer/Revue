import Foundation
import Security

/// Stores one token per account. Tokens never go into the accounts file.
public protocol TokenVault: Sendable {
    func token(for accountID: UUID) throws -> String?
    func store(_ token: String, for accountID: UUID) throws
    func removeToken(for accountID: UUID) throws
}

public struct KeychainError: Error, Equatable {
    public let status: OSStatus
}

public struct KeychainTokenVault: TokenVault {
    /// When a saved token can be read, and whether it may leave the device it was saved on.
    public enum Accessibility: Sendable {
        /// Nothing is asked of the Keychain, so the system decides. The Mac app uses this and always has.
        case systemDefault
        /// Readable once the device was unlocked after a restart, also while it is locked again, and never
        /// copied to another device with a backup. For the iPhone: a token belongs to the phone it was
        /// typed on, and a refresh in the background has to read it.
        case afterFirstUnlockThisDeviceOnly
    }

    private let service: String
    private let accessibility: Accessibility

    public init(service: String = "com.shumer.Revue.token", accessibility: Accessibility = .systemDefault) {
        self.service = service
        self.accessibility = accessibility
    }

    /// What finds the token of an account. It never names an accessibility, so a token is found
    /// however it was saved.
    func query(_ accountID: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: accountID.uuidString]
    }

    /// What a token saved for the first time is stored with. A token that is replaced keeps what it has.
    func newItem(_ accountID: UUID, data: Data) -> [CFString: Any] {
        var item = query(accountID)
        item[kSecValueData] = data
        item[kSecAttrLabel] = "Revue GitHub token"
        switch accessibility {
        case .systemDefault: break
        case .afterFirstUnlockThisDeviceOnly: item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        return item
    }

    public func token(for accountID: UUID) throws -> String? {
        var request = query(accountID)
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    public func store(_ token: String, for accountID: UUID) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(query(accountID) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(newItem(accountID, data: data) as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func removeToken(for accountID: UUID) throws {
        let status = SecItemDelete(query(accountID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
