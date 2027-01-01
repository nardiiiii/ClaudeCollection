import UIKit
import WebKit

/// Gives the page its files, which are inside the app, and passes what it asks to the Mac over the verified link.
/// The page never has the key: it shows a token that is worth nothing outside here. The frames with text written by others do not even have that.
@MainActor
final class PageHandler: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "collection"
    static let home = URL(string: "collection://app/")!

    /// New at each launch.
    let token = (0..<4).map { _ in String(format: "%016llx", UInt64.random(in: .min ... .max)) }.joined()

    private unowned let link: MacLink
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var icons: [String: Data] = [:]

    private static let folder = Bundle.main.resourceURL?.appendingPathComponent("web")
    /// The only files served, by name, so that no path can lead elsewhere. The same of `PhoneServer` on the Mac.
    private static let pages: Set = ["index.html", "phone.css", "phone.js", "icon.png", "conversation.html", "conversation.css", "conversation.js",
                                     "mac.css", "rich.js", "host.js", "markdown-it.min.js", "purify.min.js",
                                     "live.js", "sheet.js", "compose.js", "compose.css", "files.js", "git.js", "diagram.html", "diagram.js"]
    private static let sharedPages: Set = ["katex.min.css", "katex.min.js", "mermaid.min.js"]
    /// What is shown in frames, isolated from the page.
    static let frames: Set = ["/conversation.html", "/diagram.html"]
    private static let types = ["html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8", "js": "text/javascript; charset=utf-8", "png": "image/png", "woff2": "font/woff2"]

    init(link: MacLink) { self.link = link }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        // Holding `task` also keeps its identifier from being given to another one.
        running[id] = Task { [weak self] in
            await self?.answer(task)
            // A stopped task is no longer here, and its place must not be touched.
            if !Task.isCancelled { self?.running[id] = nil }
        }
    }

    /// From here on WebKit does not accept a word about this task: whoever writes checks `Task.isCancelled` first, on this same thread.
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        running.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    private func answer(_ task: any WKURLSchemeTask) async {
        guard let url = task.request.url, url.host() == "app" else { return finish(task, 404) }
        let path = url.path(percentEncoded: false)
        if path.hasPrefix("/api/") { return await forward(task, url, path) }
        guard task.request.httpMethod == "GET" else { return finish(task, 405) }
        if let (type, data) = file(path) { return finish(task, 200, type, data, path: path) }
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[1].hasSuffix(".png"), parts[1].count <= 64 else { return finish(task, 404) }
        let name = String(parts[1].dropLast(4))
        let picture = switch parts[0] {
        case "symbol": symbol(name)
        case "filetype": await fileIcon(name)
        default: nil as Data?
        }
        guard !Task.isCancelled else { return }
        if let picture { finish(task, 200, "image/png", picture, path: path) } else { finish(task, 404) }
    }

    // MARK: What is in the app

    private func file(_ path: String) -> (String, Data)? {
        let name = path == "/" ? "index.html" : String(path.dropFirst())
        let inside: String
        if Self.pages.contains(name) { inside = "phone/" + name }
        else if Self.sharedPages.contains(name) || name.wholeMatch(of: #/fonts/KaTeX_[A-Za-z0-9-]+\.woff2/#) != nil { inside = name }
        else { return nil }
        guard let file = Self.folder?.appendingPathComponent(inside), let data = try? Data(contentsOf: file) else { return nil }
        return (Self.types[file.pathExtension] ?? "text/plain", data)
    }

    /// In a square, so that every symbol keeps its proportions to the others. The colour is given by the page.
    private func symbol(_ name: String) -> Data? {
        if let known = icons["symbol/" + name] { return known }
        guard name.wholeMatch(of: #/[a-z0-9.]+/#) != nil,
              let image = name == "claude" ? UIImage(named: "Claude") : UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 64)),
              image.size.width > 0, image.size.height > 0 else { return nil }
        let side: CGFloat = 96, fit = side / max(image.size.width, image.size.height), scale = image.size.width < 40 ? fit : min(1, fit)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { _ in
            image.withTintColor(.black, renderingMode: .alwaysOriginal).draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        icons["symbol/" + name] = png
        return png
    }

    /// Asked without the token, because pictures cannot carry it: only letters and digits leave, and only an icon comes back.
    private func fileIcon(_ name: String) async -> Data? {
        if let known = icons["filetype/" + name] { return known }
        guard name.wholeMatch(of: #/[A-Za-z0-9]+/#) != nil, let host = link.host, let key = link.mac?.key,
              let (status, body) = try? await MacConnection.ask(host, MacRequest(target: "/api/filetype?name=\(name)", key: key), within: 5), status == 200 else { return nil }
        if icons.count < 400 { icons["filetype/" + name] = body }
        return body
    }

    // MARK: What only the Mac knows

    private func forward(_ task: any WKURLSchemeTask, _ url: URL, _ path: String) async {
        let request = task.request
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)" else { return finish(task, 401) }
        // The link itself is not the business of the page.
        guard path != "/api/pair", path != "/api/mac", let method = request.httpMethod, ["GET", "POST"].contains(method) else { return finish(task, 404) }
        guard let host = link.host, let key = link.mac?.key else { return fail(task) }
        var question = MacRequest(method: method, target: url.path(percentEncoded: true) + (url.query(percentEncoded: true).map { "?" + $0 } ?? ""), key: key)
        for name in ["Content-Type", "Accept"] { question.headers[name] = request.value(forHTTPHeaderField: name) }
        question.body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
        let connection = MacConnection(host)
        defer { connection.cancel() }
        do {
            try await connection.open(within: 5)
            let head = try await connection.send(question)
            guard !Task.isCancelled else { return }
            task.didReceive(response(url, head.status, head.type))
            while let piece = try await connection.next() {
                guard !Task.isCancelled else { return }
                task.didReceive(piece)
            }
            guard !Task.isCancelled else { return }
            task.didFinish()
        } catch {
            guard !Task.isCancelled else { return }
            fail(task)
            // Fallen after the Mac had answered: the page tries again by itself, and only if that fails too the Mac is looked for.
            if error as? LinkFailure != .broken, link.host == host { link.lost() }
        }
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var all = Data(), piece = [UInt8](repeating: 0, count: 64 * 1024)
        while all.count <= 1 << 20 {
            let count = stream.read(&piece, maxLength: piece.count)
            guard count > 0 else { break }
            all.append(contentsOf: piece[..<count])
        }
        return all
    }

    // MARK: Answers

    /// As without a network: the page knows what to do.
    private func fail(_ task: any WKURLSchemeTask) { task.didFailWithError(URLError(.cannotConnectToHost)) }

    private func finish(_ task: any WKURLSchemeTask, _ status: Int, _ type: String = "text/plain", _ data: Data = Data(), path: String? = nil) {
        guard !Task.isCancelled, let url = task.request.url else { return }
        task.didReceive(response(url, status, type, path: path))
        task.didReceive(data)
        task.didFinish()
    }

    private func response(_ url: URL, _ status: Int, _ type: String, path: String? = nil) -> URLResponse {
        // In the isolated frames 'self' does not hold for a scheme of our own. They have no network at all: text written by Claude cannot contact anyone.
        let scheme = Self.scheme + ":", connect = path.map(Self.frames.contains) == false ? scheme : "'none'"
        let policy = path == nil ? "default-src 'none'" : "default-src 'none'; script-src \(scheme); style-src \(scheme) 'unsafe-inline'; img-src \(scheme) blob: data:; "
            + "font-src \(scheme); connect-src \(connect); frame-src \(scheme); base-uri 'none'; form-action 'none'"
        var fields = ["Content-Type": type, "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer", "Content-Security-Policy": policy]
        // Files and icons say nothing about the user, and the frames are nobody's: to them everything comes from elsewhere. Never for the answers of the Mac.
        if path != nil { fields["Access-Control-Allow-Origin"] = "*" }
        return HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields) ?? URLResponse()
    }
}
