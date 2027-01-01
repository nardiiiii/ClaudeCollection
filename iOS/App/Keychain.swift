import Foundation
import Security

/// The Mac this phone is linked to. Kept whole in the Keychain, because the key opens the Mac to whoever holds it.
struct KnownMac: Codable, Equatable {
    /// Received with the QR code; only another code changes it.
    let identity: Data
    let key: String
    let port: UInt16
    var address: IPv4
    /// Where it was found, from the most recent.
    var networks: [LocalNetwork]
}

/// One item, readable only on this phone and only while it is unlocked: neither backups nor iCloud take it elsewhere.
enum Keychain {
    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "mac", kSecAttrAccount: "linked"]

    enum Failure: Error { case status(OSStatus) }

    /// Nil if there is none. An error is not the same: the item may be there, and must not be taken for lost.
    static func load() throws -> KnownMac? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw Failure.status(status) }
        return try? JSONDecoder().decode(KnownMac.self, from: data)
    }

    static func save(_ mac: KnownMac) throws {
        let values: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(mac), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure.status(status) }
    }

    static func remove() { SecItemDelete(item as CFDictionary) }
}
