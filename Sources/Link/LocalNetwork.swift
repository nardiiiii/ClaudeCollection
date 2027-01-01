import Foundation

/// An IPv4 address, kept as a number so that masks and ranges are plain arithmetic.
struct IPv4: Hashable, Codable, CustomStringConvertible {
    let value: UInt32   // host order: 192.168.1.20 -> 0xC0A80114

    init(_ value: UInt32) {
        self.value = value
    }

    /// Strict on purpose: a QR code or a saved address must say exactly one address, not guess at "01" or " 1".
    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var result: UInt32 = 0
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ ("0"..."9").contains($0) }),
                  part.count == 1 || part.first != "0", let byte = UInt32(part), byte <= 255
            else { return nil }
            result = result << 8 | byte
        }
        self.value = result
    }

    var description: String {
        "\(value >> 24 & 0xFF).\(value >> 16 & 0xFF).\(value >> 8 & 0xFF).\(value & 0xFF)"
    }

    /// Home networks, VPNs and shared addresses, plus this same device; nothing that comes from the internet.
    var isPrivate: Bool {
        value >> 24 == 10                       // 10/8
            || value & 0xFFF0_0000 == 0xAC10_0000   // 172.16/12
            || value & 0xFFFF_0000 == 0xC0A8_0000   // 192.168/16
            || value & 0xFFC0_0000 == 0x6440_0000   // 100.64/10
            || value & 0xFFFF_0000 == 0xA9FE_0000   // 169.254/16
            || value >> 24 == 127                   // 127/8
    }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let address = IPv4(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid IPv4 address"))
        }
        self = address
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// A network where the Mac was found, or the one this device is on.
struct LocalNetwork: Codable, Equatable {
    var address: IPv4     // of the Mac there, or of this device
    var prefix: Int       // 8...30; clamped here, also when decoding, so a damaged file cannot make huge ranges

    init(address: IPv4, prefix: Int) {
        self.address = address
        self.prefix = min(max(prefix, 8), 30)
    }

    /// Decoding goes through `init` so that the clamp also applies to saved values.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(address: try container.decode(IPv4.self, forKey: .address),
                  prefix: try container.decode(Int.self, forKey: .prefix))
    }

    private enum CodingKeys: String, CodingKey { case address, prefix }

    /// The network address, as a number; `UInt64` keeps the end of a /8 from overflowing.
    private var first: UInt64 { UInt64(address.value & mask) }
    private var size: UInt64 { UInt64(1) << UInt64(32 - prefix) }
    private var mask: UInt32 { UInt32.max << UInt32(32 - prefix) }

    func contains(_ other: IPv4) -> Bool {
        UInt64(other.value) >= first && UInt64(other.value) < first + size
    }

    /// The same network, whatever the address in it.
    func isSame(as other: LocalNetwork) -> Bool {
        prefix == other.prefix && first == other.first
    }

    /// Larger than 1,024 addresses: only the 256 around `address` are tried.
    var isTooLarge: Bool { prefix < 22 }

    /// The addresses to try: all but the first and last of the network. Each one costs a connection attempt, so
    /// a large network is reduced to the /24 block that contains `address`.
    var candidates: [IPv4] {
        if isTooLarge {
            let block = UInt64(address.value & 0xFFFF_FF00)
            return (block..<block + 256)
                .filter { $0 != first && $0 != first + size - 1 }
                .map { IPv4(UInt32($0)) }
        }
        return (first + 1..<first + size - 1).map { IPv4(UInt32($0)) }
    }

    static let maxRemembered = 5

    /// Puts `network` first, replacing the same one, and forgets the oldest above five.
    static func remembering(_ network: LocalNetwork, in list: [LocalNetwork]) -> [LocalNetwork] {
        Array(([network] + list.filter { !$0.isSame(as: network) }).prefix(maxRemembered))
    }

    /// Wi-Fi and cable of this device, by name of interface ("en…"), without VPNs and without 169.254 addresses.
    static func ofThisDevice() -> [LocalNetwork] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var found: [(name: String, network: LocalNetwork)] = []
        for i in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let i = i?.pointee, let a = i.ifa_addr, let m = i.ifa_netmask,
                  a.pointee.sa_family == UInt8(AF_INET), m.pointee.sa_family == UInt8(AF_INET),
                  i.ifa_flags & UInt32(IFF_UP) != 0
            else { continue }
            let name = String(cString: i.ifa_name)
            #if os(iOS)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue } // the second when the Mac uses the hotspot of this iPhone
            #else
            guard name.hasPrefix("en") else { continue }
            #endif
            let address = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let network = LocalNetwork(address: IPv4(address), prefix: mask.nonzeroBitCount)
            if IPv4(address).value & 0xFFFF_0000 != 0xA9FE_0000 { found.append((name, network)) }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.network)
    }
}
