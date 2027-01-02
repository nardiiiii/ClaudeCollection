#if os(iOS)
import Foundation
import Security

/// The keys that open the notices, one for each Mac, shared by the app and by the extension that runs while the phone is locked.
enum NoticeKeys {
    struct Entry: Codable {
        /// `KnownMac.id`.
        let mac: String
        let link: String, key: Data
    }
    struct Failure: Error { let status: OSStatus }

    private static let service = "notices"

    /// The group of both has the code of the team in front, which only who installs the app knows: it is read from an item of ours.
    private static func group() throws -> String {
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "notices-group", kSecAttrAccount: "seed"]
        let query = item.merging([kSecReturnAttributes: true]) { $1 } as CFDictionary
        var found: CFTypeRef?
        var status = SecItemCopyMatching(query, &found)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging([kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, kSecReturnAttributes: true]) { $1 } as CFDictionary, &found)
        }
        guard status == errSecSuccess, let own = (found as? [CFString: Any])?[kSecAttrAccessGroup] as? String, let team = own.split(separator: ".").first else {
            throw Failure(status: status)
        }
        return team + ".local.claudeprojects.notices"
    }

    private static func item(_ mac: String) throws -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: mac, kSecAttrAccessGroup: try group()]
    }

    static func save(_ entry: Entry) throws {
        let item = try item(entry.mac)
        // Needed while the phone is locked, but never before its first unlocking.
        let values: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(entry), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func all() throws -> [Entry] {
        var found: CFTypeRef?
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccessGroup: try group(),
                                      kSecMatchLimit: kSecMatchLimitAll, kSecReturnData: true]
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let all = found as? [Data] else { throw Failure(status: status) }
        return all.compactMap { try? JSONDecoder().decode(Entry.self, from: $0) }
    }

    static func remove(mac: String) { if let item = try? item(mac) { SecItemDelete(item as CFDictionary) } }
}
#endif
