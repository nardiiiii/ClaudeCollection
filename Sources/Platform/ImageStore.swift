import Foundation

/// Images arrive inside the messages, as text. On disk they take no memory and Quick Look can open them.
/// They are copies: the originals stay in Claude Code's own files, so the folder is emptied at each launch.
enum ImageStore {
    private static let extensions = ["image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp"]
    static let folder = URL.cachesDirectory
        .appendingPathComponent(Paths.dataFolderName).appendingPathComponent("Immagini")

    static func empty() { try? FileManager.default.removeItem(at: folder) }

    /// From an `image` block. Nil if it holds no picture this app knows.
    static func save(_ block: JSONObject) -> URL? {
        guard block["type"] as? String == "image", let source = block["source"] as? JSONObject,
              let ext = extensions[source["media_type"] as? String ?? ""],
              let text = source["data"] as? String, let data = Data(base64Encoded: text) else { return nil }
        return save(data, extension: ext)
    }

    /// The same content always has the same name, so reading a chat again writes nothing.
    static func save(_ data: Data, extension ext: String) -> URL? {
        let name = Digest.hex(data, bytes: 12)
        let url = folder.appendingPathComponent("\(name).\(ext)")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        do {
            // Screenshots may be private.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.writeWhole(to: url)
            return url
        } catch { return nil }
    }
}
