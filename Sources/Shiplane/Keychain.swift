import Foundation
import Security

/// Access tokens live only in the Keychain, one generic password per account.
enum Keychain {
    private static let service = "com.benesatay.shiplane"

    static func token(for accountID: UUID) -> String? {
        var query = baseQuery(accountID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func setToken(_ token: String?, for accountID: UUID) {
        SecItemDelete(baseQuery(accountID) as CFDictionary)
        guard let token, !token.isEmpty else { return }
        var query = baseQuery(accountID)
        query[kSecValueData as String] = Data(token.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func baseQuery(_ accountID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: accountID.uuidString]
    }
}
