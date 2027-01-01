import Foundation

/// The version of what the app and the Mac say to each other. It goes up only for changes that are not compatible.
enum LinkProtocol {
    static let current = 1
    /// The oldest version of the other side that still works.
    static let minimum = 1
    static let header = "Collection-Protocol"
}

/// What the QR code of the Mac holds.
/// Parsed by hand: `Dictionary(uniqueKeysWithValues:)` would crash on a repeated field, and the text comes from a camera.
struct LinkCode: Equatable {
    enum Problem: Error { case notOurs, invalid, tooNew }

    var identity: Data      // exactly 32 bytes
    var address: IPv4
    var prefix: Int         // 8...30
    var port: UInt16        // not 0
    var code: String        // not empty, max 200 characters, only ASCII letters and digits

    /// Of the code itself, apart from the version of the protocol.
    private static let format = 1

    var text: String {
        let i = identity.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "claudecollection://link?v=\(Self.format)&i=\(i)&a=\(address)&n=\(prefix)&p=\(port)&c=\(code)"
    }

    /// Reads the text of a QR code. A newer version is reported apart, so the app can ask for an update.
    static func read(_ text: String) throws -> LinkCode {
        guard let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "claudecollection", parts.host?.lowercased() == "link"
        else { throw Problem.notOurs }

        // Unknown fields are ignored; a repeated known field makes the code invalid, after the version check.
        let known = ["v", "i", "a", "n", "p", "c"]
        var values: [String: String] = [:]
        var repeated = Set<String>()
        for item in parts.queryItems ?? [] where known.contains(item.name) {
            if values[item.name] != nil { repeated.insert(item.name) }
            values[item.name] = item.value ?? ""
        }

        guard let v = values["v"], isDigits(v) else { throw Problem.invalid }
        // Digits too large for Int are certainly a newer version.
        guard let version = Int(v), version <= format else { throw Problem.tooNew }
        guard version >= 1, repeated.isEmpty else { throw Problem.invalid }

        // Base64url without padding: `+` and `/` and `=` are not part of it.
        guard let i = values["i"], !i.contains(where: { "+/=".contains($0) }) else { throw Problem.invalid }
        var standard = i.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while standard.count % 4 != 0 { standard += "=" }
        guard let identity = Data(base64Encoded: standard), identity.count == 32 else { throw Problem.invalid }

        guard let a = values["a"], let address = IPv4(a) else { throw Problem.invalid }

        guard let n = values["n"], isDigits(n), let prefix = Int(n), (8...30).contains(prefix) else { throw Problem.invalid }

        guard let p = values["p"], isDigits(p), let port = UInt16(p), port != 0 else { throw Problem.invalid }

        guard let c = values["c"], !c.isEmpty, c.count <= 200, c.allSatisfy(isAlphanumeric) else { throw Problem.invalid }

        return LinkCode(identity: identity, address: address, prefix: prefix, port: port, code: c)
    }

    private static func isDigits(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func isAlphanumeric(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber) // a range of letters would also hold the accented ones
    }
}
