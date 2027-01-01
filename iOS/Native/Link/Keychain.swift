import Foundation
import Security

/// The linked Macs, one item each, readable only on this phone and only while it is unlocked: neither backups nor iCloud take them elsewhere.
enum Keychain {
    enum Failure: Error { case status(OSStatus) }

    private static let service = "macs"

    private static func item(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    /// An error is not the same as none: the Macs may be there, and must not be taken for lost.
    static func load() throws -> [KnownMac] {
        var found: CFTypeRef?
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecMatchLimit: kSecMatchLimitAll, kSecReturnData: true]
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let all = found as? [Data] else { throw Failure.status(status) }
        return all.compactMap { try? JSONDecoder().decode(KnownMac.self, from: $0) }
    }

    static func save(_ mac: KnownMac) throws {
        let item = item(mac.id)
        let values: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(mac), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure.status(status) }
    }

    static func remove(_ mac: KnownMac) { SecItemDelete(item(mac.id) as CFDictionary) }
}
