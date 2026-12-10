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
    private let service: String

    public init(service: String = "com.shumer.Revue.token") {
        self.service = service
    }

    private func query(_ accountID: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: accountID.uuidString]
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
            var item = query(accountID)
            item[kSecValueData] = data
            item[kSecAttrLabel] = "Revue GitHub token"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func removeToken(for accountID: UUID) throws {
        let status = SecItemDelete(query(accountID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
