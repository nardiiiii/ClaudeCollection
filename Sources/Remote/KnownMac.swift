import Foundation

/// A Mac this phone is linked to. Kept whole in the Keychain, because the key opens the Mac to whoever holds it.
struct KnownMac: Codable, Equatable, Identifiable {
    /// Received with the QR code; only another code changes it.
    let identity: Data
    /// A new code of the same Mac renews it.
    var key: String
    var port: UInt16
    var address: IPv4
    /// Where it was found, from the most recent.
    var networks: [LocalNetwork]
    /// As the Mac calls itself.
    var name: String
    /// Chosen on the phone: it wins over `name`.
    var ownName: String?
    var order: Int
    var added: Date

    var id: String { identity.map { String(format: "%02x", $0) }.joined() }
    var shownName: String { ownName ?? (name.isEmpty ? "Mac" : name) }

    init(identity: Data, key: String, port: UInt16, address: IPv4, networks: [LocalNetwork], name: String = "", order: Int = 0, added: Date = .now) {
        (self.identity, self.key, self.port, self.address, self.networks) = (identity, key, port, address, networks)
        (self.name, self.order, self.added) = (name, order, added)
    }

    /// Also what the app saved when it knew one Mac only, without names nor order.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identity = try c.decode(Data.self, forKey: .identity)
        key = try c.decode(String.self, forKey: .key)
        port = try c.decode(UInt16.self, forKey: .port)
        address = try c.decode(IPv4.self, forKey: .address)
        networks = try c.decode([LocalNetwork].self, forKey: .networks)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        ownName = try c.decodeIfPresent(String.self, forKey: .ownName)
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        added = try c.decodeIfPresent(Date.self, forKey: .added) ?? .distantPast
    }

    static func precedes(_ a: KnownMac, _ b: KnownMac) -> Bool { (a.order, a.added) < (b.order, b.added) }
}
