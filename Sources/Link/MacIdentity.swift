import CryptoKit
import Foundation
import Security

/// What tells the user's Mac from any other device: the digest of its public key. It goes in the QR code, so the address may change.
enum MacIdentity {
    static func fingerprint(of key: P256.Signing.PublicKey) -> Data { Data(SHA256.hash(data: key.derRepresentation)) }

    /// Only the key counts: name, dates and signature of the certificate prove nothing here.
    static func fingerprint(of certificate: SecCertificate) -> Data? {
        guard let key = SecCertificateCopyKey(certificate), let raw = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
        return (try? P256.Signing.PublicKey(x963Representation: raw)).map(fingerprint(of:))
    }
}

#if os(macOS)
/// The secret half, which never leaves this Mac. In a file and not in the Keychain: the app is signed differently at each
/// version, and the Keychain would ask for the password after every update.
struct MacKey {
    let key: P256.Signing.PrivateKey
    var fingerprint: Data { MacIdentity.fingerprint(of: key.publicKey) }

    /// A missing or broken file gives a new identity, which the linked phones do not know: `isNew` tells to forget them.
    /// A file that is there but cannot be read is an error instead, or a passing problem would unlink every phone.
    static func load(from file: URL) throws -> (key: MacKey, isNew: Bool) {
        if FileManager.default.fileExists(atPath: file.path) {
            if let key = try? P256.Signing.PrivateKey(rawRepresentation: Data(contentsOf: file, options: .uncached)) { return (MacKey(key: key), false) }
            _ = try Data(contentsOf: file)
        }
        let key = P256.Signing.PrivateKey()
        try save(key.rawRepresentation, in: file)
        return (MacKey(key: key), true)
    }

    private static func save(_ data: Data, in file: URL) throws {
        let fm = FileManager.default, folder = file.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Readable only by the user from the first moment, and complete before it takes its name.
        let draft = folder.appendingPathComponent(".\(file.lastPathComponent)-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: draft) }
        guard fm.createFile(atPath: draft.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(draft.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        var saved = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? saved.setResourceValues(values)
    }

    /// The certificate is made again at each launch: phones look only at the key in it.
    func identity() -> SecIdentity? {
        guard let certificate = try? SecCertificateCreateWithData(nil, certificate() as CFData) else { return nil }
        let kind = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
        guard let secret = SecKeyCreateWithData(key.x963Representation as CFData, kind, nil) else { return nil }
        return SecIdentityCreate(nil, certificate, secret)
    }

    /// The smallest X.509 certificate that the system accepts, signed by itself.
    private func certificate() throws -> Data {
        func der(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
            let n = body.count
            return [tag] + (n < 128 ? [UInt8(n)] : n < 256 ? [0x81, UInt8(n)] : [0x82, UInt8(n >> 8), UInt8(n & 255)]) + body
        }
        let ecdsaWithSHA256 = der(0x30, [0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])
        let commonName: [UInt8] = [0x06, 0x03, 0x55, 0x04, 0x03]
        // Anyone on the network can read it, so it names the app and not the Mac.
        let name = der(0x30, der(0x31, der(0x30, commonName + der(0x0C, Array("ClaudeCollection".utf8)))))
        let validity = der(0x30, der(0x17, Array("260101000000Z".utf8)) + der(0x18, Array("99991231235959Z".utf8)))
        let version3 = der(0xA0, [0x02, 0x01, 0x02]), serial = der(0x02, [0x01])
        let content = der(0x30, version3 + serial + ecdsaWithSHA256 + name + validity + name + Array(key.publicKey.derRepresentation))
        let signature = Array(try key.signature(for: Data(content)).derRepresentation)
        return Data(der(0x30, content + ecdsaWithSHA256 + der(0x03, [0] + signature)))
    }
}
#endif
