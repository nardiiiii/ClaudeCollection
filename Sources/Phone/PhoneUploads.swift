import Foundation

/// Files that a phone sends for a message, in pieces. They wait here and join the attachments only when the message leaves: see `specs/011-native-ios/contracts/mac-api.md`.
@MainActor
final class PhoneUploads {
    typealias Answer = PhoneServer.Answer

    /// One piece, as its request describes it.
    struct Piece {
        let id: String, name: String
        /// Of the whole file.
        let size: Int
        let offset: Int

        init?(_ v: [String: String]) {
            guard let id = v["id"], id.wholeMatch(of: #/[0-9a-f]{32}/#) != nil, let size = v["size"].flatMap(Int.init), size > 0,
                  let offset = v["offset"].flatMap(Int.init), (0...size).contains(offset) else { return nil }
            (self.id, self.size, self.offset) = (id, size, offset)
            name = PhoneUploads.clean(v["name"] ?? "")
        }
    }

    private struct About: Codable, Equatable { let name: String, size: Int }

    static let maxPiece = 4 << 20, maxFile = 50 << 20, maxFiles = 10
    private static let maxWaiting = 500 << 20, maxCount = 100, kept: TimeInterval = 86_400
    /// The Mac itself needs some room.
    private static let spare = 500 << 20

    private let folder: URL
    private let attachments: URL
    private let freeSpace: (URL) -> Int

    init(folder: URL = .cachesDirectory.appendingPathComponent(Paths.dataFolderName).appendingPathComponent("Ricevuti"),
         attachments: URL = .applicationSupportDirectory.appendingPathComponent(Paths.dataFolderName).appendingPathComponent("Allegati"),
         freeSpace: @escaping (URL) -> Int = { url in
             (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage.map(Int.init) ?? .max
         }) {
        (self.folder, self.attachments, self.freeSpace) = (folder, attachments, freeSpace)
        clean()
    }

    // MARK: Receiving

    /// Why a piece is refused, said before reading it.
    func refusal(_ piece: Piece, length: Int, device: String) -> Answer? {
        guard length <= Self.maxPiece, piece.size <= Self.maxFile else { return .error("413 Content Too Large") }
        guard piece.offset + length <= piece.size else { return .error("400 Bad Request") }
        if let known = about(piece.id, device) { return known == About(name: piece.name, size: piece.size) ? nil : .error("400 Bad Request") }
        clean()
        let waiting = list(device)
        guard waiting.count < Self.maxCount, waiting.reduce(piece.size, { $0 + $1.size }) <= Self.maxWaiting else { return .error("413 Content Too Large") }
        guard freeSpace(folder.deletingLastPathComponent()) >= piece.size + Self.spare else { return .error("507 Insufficient Storage") }
        return nil
    }

    /// An empty piece only asks how much has arrived.
    func receive(_ piece: Piece, _ body: Data, device: String) -> Answer {
        // Another request may have taken the room while this one arrived.
        if let refusal = refusal(piece, length: body.count, device: device) { return refusal }
        let url = place(piece.id, device), received = size(of: url)
        guard piece.offset == received else {
            var answer = Answer.json(["received": received])
            if !body.isEmpty { answer.status = "409 Conflict" }
            return answer
        }
        do {
            if about(piece.id, device) == nil {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try Data().write(to: url)
                try JSONEncoder().encode(About(name: piece.name, size: piece.size)).write(to: url.appendingPathExtension("json"))
            }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            do {
                try file.seek(toOffset: UInt64(received))
                try file.write(contentsOf: body)
            } catch {
                try? file.truncate(atOffset: UInt64(received)) // half a piece would be taken for a whole one
                throw error
            }
            return .json(["received": received + body.count])
        } catch { return .error("507 Insufficient Storage") }
    }

    // MARK: Leaving

    /// A file that has joined the attachments, and where it was waiting.
    struct Taken { let url: URL; fileprivate let from: URL }

    /// All of them or none.
    func take(_ ids: [String], device: String) throws -> [Taken] {
        let missing = EngineError(code: "attachmentMissing", message: "Un allegato non è arrivato per intero sul Mac. Riprova a inviare il messaggio.")
        let found = try ids.map { id in
            guard id.wholeMatch(of: #/[0-9a-f]{32}/#) != nil, let about = about(id, device), size(of: place(id, device)) == about.size else { throw missing }
            return (place(id, device), about)
        }
        var taken: [Taken] = []
        do {
            try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
            for (url, about) in found {
                let target = FileOps.uniqueURL(for: about.name, in: attachments, suffix: "")
                try FileManager.default.moveItem(at: url, to: target)
                taken.append(Taken(url: target, from: url))
            }
        } catch {
            putBack(taken)
            throw EngineError(code: "failed", message: "Il Mac non ha potuto salvare gli allegati: \(error.localizedDescription)")
        }
        return taken
    }

    /// The message did not leave.
    func putBack(_ taken: [Taken]) { for t in taken { try? FileManager.default.moveItem(at: t.url, to: t.from) } }

    /// The message has left.
    func forget(_ taken: [Taken]) { for t in taken { try? FileManager.default.removeItem(at: t.from.appendingPathExtension("json")) } }

    func forget(device: String) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(device)) }

    // MARK: Waiting files

    private func place(_ id: String, _ device: String) -> URL { folder.appendingPathComponent(device).appendingPathComponent(id) }

    private func size(of url: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0 }

    private func about(_ id: String, _ device: String) -> About? {
        let url = place(id, device)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return (try? Data(contentsOf: url.appendingPathExtension("json"))).flatMap { try? JSONDecoder().decode(About.self, from: $0) }
    }

    private func list(_ device: String) -> [About] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(device).path)) ?? []).filter { !$0.hasSuffix(".json") }.compactMap { about($0, device) }
    }

    /// What no message has taken in a day.
    private func clean() {
        let files = FileManager.default
        for device in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            for url in (try? files.contentsOfDirectory(at: device, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where url.pathExtension.isEmpty {
                guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, Date.now.timeIntervalSince(date) > Self.kept else { continue }
                try? files.removeItem(at: url)
                try? files.removeItem(at: url.appendingPathExtension("json"))
            }
        }
    }

    /// Only a name, never a place: what could lead elsewhere, hide the file or break the reference in the message goes away.
    nonisolated static func clean(_ name: String) -> String {
        let bad: Set<Character> = ["/", "\\", ":", "\""]
        let good = name.filter { c in !bad.contains(c) && !c.isNewline && !c.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
        let text = String(good.drop { $0 == "." || $0.isWhitespace }).trimmingCharacters(in: .whitespaces)
        let end = (text as NSString).pathExtension, ext = end.isEmpty || end.utf8.count > 20 ? "" : "." + end
        var base = String(text.dropLast(ext.count))
        while base.utf8.count > 150 { base.removeLast() } // a name on the disk has at most 255 bytes
        return (base.isEmpty ? "Allegato" : base) + ext
    }
}
