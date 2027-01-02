import CryptoKit
import Foundation

/// What a notification says when the app is closed. Apple carries it without being able to read it: see `specs/011-native-ios/contracts/push.md`.
struct Notice: Codable, Equatable {
    /// Names, as the user reads them.
    var mac: String, project: String, title: String
    /// `RemoteOverview.Attention.Kind`.
    var kind: String
    /// Where a touch leads: the ids of the project and of the chat.
    var projectID: String, chat: String
    /// The notice itself, so that the app does not tell it twice.
    var attention: String

    static func words(_ kind: String) -> String? {
        switch kind {
        case "needsAnswer": "Aspetta una tua risposta"
        case "finished": "Ha finito"
        case "failed": "Si è fermata per un errore"
        default: nil
        }
    }
}

/// Closed by the Mac and opened by the phone that made the key. `link` is not secret, but a box does not open under another one.
enum NoticeBox {
    enum Failure: Error { case unreadable }

    static func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    static func close(_ notice: Notice, key: Data, link: String) throws -> String {
        let sealed = try AES.GCM.seal(JSONEncoder().encode(notice), using: SymmetricKey(data: key), authenticating: Data(link.utf8))
        guard let all = sealed.combined else { throw Failure.unreadable }
        return all.base64EncodedString()
    }

    static func open(_ text: String, key: Data, link: String) throws -> Notice {
        guard let all = Data(base64Encoded: text) else { throw Failure.unreadable }
        return try JSONDecoder().decode(Notice.self, from: AES.GCM.open(AES.GCM.SealedBox(combined: all), using: SymmetricKey(data: key), authenticating: Data(link.utf8)))
    }
}
