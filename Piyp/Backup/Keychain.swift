import Foundation
import PiypCore
import Security

/// The WebDAV password, stored on this device only.
enum Keychain {
    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Le trousseau a refusé le mot de passe (code \(status))." }
    }

    private static func query(for account: WebDAVAccount) -> [CFString: Any] {
        [
            kSecClass: kSecClassInternetPassword,
            kSecAttrServer: account.serverURL.absoluteString,
            kSecAttrAccount: account.username,
        ]
    }

    static func password(for account: WebDAVAccount) -> String? {
        var query = query(for: account)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func setPassword(_ password: String, for account: WebDAVAccount) throws {
        removePassword(for: account)
        var item = query(for: account)
        item[kSecValueData] = Data(password.utf8)
        // The nightly backup runs while the iPhone is locked.
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    static func removePassword(for account: WebDAVAccount) {
        SecItemDelete(query(for: account) as CFDictionary)
    }
}
