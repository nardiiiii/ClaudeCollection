import Foundation

/// A file that goes with a message: of the phone, and then it is sent to the Mac in pieces, or already in the project.
struct Attachment: Codable, Identifiable, Equatable, Sendable {
    enum State: Equatable {
        case waiting
        /// From 0 to 1.
        case uploading(Double)
        case ready
        /// For the user.
        case failed(String)
    }

    struct Problem: LocalizedError { let errorDescription: String? }

    /// Also the name the Mac knows it by until the message leaves.
    let id: String
    let name: String
    let size: Int
    /// Name of the copy kept with the drafts; nil for a file of the project.
    let file: String?
    /// In the project; nil for a file of the phone.
    let path: String?

    static let most = 10
    static let largest = 50 << 20

    /// A copy, because what was picked can be read only for a moment.
    nonisolated static func adopt(_ source: URL, name: String, into folder: URL) throws -> Attachment {
        let values = try? source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard let values, values.isRegularFile == true, let size = values.fileSize else { throw Problem(errorDescription: "“\(name)” non si può leggere.") }
        guard size > 0 else { throw Problem(errorDescription: "“\(name)” è vuoto.") }
        guard size <= largest else { throw Problem(errorDescription: "“\(name)” è troppo grande: ogni file può arrivare a 50 MB.") }
        let id = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined(), copy = folder.appendingPathComponent(id)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var place = folder, out = URLResourceValues()
            out.isExcludedFromBackup = true
            try? place.setResourceValues(out)
            try FileManager.default.copyItem(at: source, to: copy)
            #if os(iOS)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: copy.path)
            #endif
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw Problem(errorDescription: "“\(name)” non si può copiare: \(error.localizedDescription)")
        }
        return Attachment(id: id, name: name, size: size, file: id, path: nil)
    }

    static func inProject(_ path: String, name: String, size: Int) -> Attachment { Attachment(id: path, name: name, size: size, file: nil, path: path) }
}

extension MacSession {
    enum PieceOutcome: Equatable {
        /// How much the Mac has in all.
        case received(Int)
        /// For the user: trying again at once is no use.
        case refused(String)
        /// Nobody answered, or the link fell.
        case lost
    }

    /// An empty piece only asks how much has arrived. Repeating one does no harm.
    func sendPiece(_ a: Attachment, from offset: Int, _ body: Data) async -> PieceOutcome {
        let values = [("id", a.id), ("name", a.name), ("size", String(a.size)), ("offset", String(offset))]
        let request = MacRequest(method: "POST", target: Self.target("/api/attachment", values), key: mac.key, headers: ["Content-Type": "application/octet-stream"], body: body)
        guard let (status, answer) = try? await MacConnection.ask(host, request, within: 5, silence: 60) else { return .lost }
        switch status {
        case 200, 409:
            let received = ((try? JSONSerialization.jsonObject(with: answer)) as? JSONObject)?["received"] as? Int
            return received.map { .received($0) } ?? .lost
        case 401: return .refused("il collegamento è stato tolto dal Mac")
        case 403: return .refused("questo iPhone può solo leggere")
        case 413: return .refused("il Mac ha già troppi file in attesa da questo iPhone")
        case 507: return .refused("sul Mac non c'è abbastanza spazio")
        case 400..<500: return .refused("il Mac non ha accettato il file")
        default: return .lost
        }
    }
}

/// Sends the files of one message, one at a time, from where the Mac has got to.
@MainActor
enum Uploads {
    /// Small enough that the progress moves and a fallen link costs little. The Mac takes up to 4 MB.
    static let piece = 1 << 20
    private static let attempts = 6

    /// `report` says how it goes, and answers false once the file is no longer wanted.
    static func send(_ a: Attachment, from file: URL, to session: MacSession, pause: TimeInterval = 2, report: (Attachment.State) -> Bool) async {
        var sent: Int?, best = 0, failures = 0
        while true {
            // Without a link nothing goes wrong: it waits for the Mac to come back.
            guard session.isLinked else {
                guard report(.waiting) else { return }
                try? await Task.sleep(for: .seconds(pause))
                continue
            }
            guard report(.uploading(Double(sent ?? 0) / Double(a.size))) else { return }
            var body = Data()
            if let sent {
                guard let data = await read(file, from: sent), !data.isEmpty else { _ = report(.failed("il file non è più leggibile su questo iPhone")); return }
                body = data
            }
            switch await session.sendPiece(a, from: sent ?? 0, body) {
            case .received(let n):
                if n >= a.size { _ = report(.ready); return }
                // Only going forward is a success, or a link that falls at every piece would never end.
                if n > best { (best, failures) = (n, 0) } else if sent != nil { failures += 1 }
                sent = max(n, 0)
            case .refused(let reason): _ = report(.failed(reason)); return
            case .lost:
                failures += 1
                sent = nil // how much arrived is for the Mac to say
                try? await Task.sleep(for: .seconds(pause))
            }
            if failures >= attempts { _ = report(.failed("l'invio si è interrotto")); return }
        }
    }

    private nonisolated static func read(_ file: URL, from offset: Int) async -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        try? handle.seek(toOffset: UInt64(offset))
        return try? handle.read(upToCount: piece)
    }
}
