import Foundation
import Network

/// A phone that may read. Only the digest of its key is kept, so the saved data opens nothing.
struct PhoneDevice: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let added: Date
    let keyDigest: String
}

/// Shows projects and saved chats to the phones linked with a QR code. They can only read: no request changes a chat or reaches Claude.
/// The connection is plain HTTP, so it is meant for the home network, also reached through a VPN.
@MainActor
final class PhoneServer: ObservableObject {
    enum State: Equatable {
        case off, starting, on(URL), failed(String)
        /// The Mac has another address, or none: `expected` is the one the phones know.
        case waiting(expected: String)
    }

    @Published private(set) var state = State.off
    @Published private(set) var devices: [PhoneDevice]
    /// What the QR code holds, while a new phone can be linked.
    @Published private(set) var pairing: URL?

    /// Always the same, so that the address saved on the phone stays valid.
    nonisolated static let standardPort: UInt16 = 47615
    private static let enabledKey = "phoneEnabled", addressKey = "phoneAddress", devicesKey = "phoneDevices"

    private let content: PhoneContent
    private let webFolder: URL?
    private let defaults: UserDefaults
    private let port: UInt16
    private let currentAddress: () -> String?
    private var listener: NWListener?
    private var monitor: NWPathMonitor?
    private var activity: NSObjectProtocol?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    /// Works once, for ten minutes.
    private var pairingCode: String?
    private var pairingEnd: Task<Void, Never>?

    private static let maxConnections = 32
    private static let maxHead = 16 * 1024, maxBody = 400 * 1024
    /// The only files served, by name, so that no path can lead elsewhere. Those of the second list are in the folder above.
    private static let pages: Set = ["index.html", "phone.css", "phone.js", "icon.png", "conversation.html", "conversation.css", "conversation.js",
                                     "mac.css", "rich.js", "host.js", "markdown-it.min.js", "purify.min.js"]
    private static let sharedPages: Set = ["katex.min.css", "katex.min.js"]
    private static let types = ["html": "text/html", "css": "text/css", "js": "text/javascript", "png": "image/png", "woff2": "font/woff2"]

    init(webFolder: URL? = Bundle.main.resourceURL?.appendingPathComponent("web/phone"), defaults: UserDefaults = .standard, port: UInt16 = standardPort,
         address: @escaping () -> String? = { PhoneServer.localAddress() }, source: PhoneSource) {
        self.webFolder = webFolder
        self.defaults = defaults
        self.port = port
        currentAddress = address
        content = PhoneContent(source: source)
        devices = defaults.data(forKey: Self.devicesKey).flatMap { try? JSONDecoder().decode([PhoneDevice].self, from: $0) } ?? []
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledKey) }

    /// The network the Mac is on now becomes the one where the phones find it.
    func enable() {
        guard let address = currentAddress() else { state = .failed("Il Mac non è collegato a una rete locale."); return }
        closeListener()
        defaults.set(address, forKey: Self.addressKey)
        defaults.set(true, forKey: Self.enabledKey)
        resume()
    }

    /// The linked phones are remembered for the next time.
    func disable() {
        defaults.set(false, forKey: Self.enabledKey)
        monitor?.cancel()
        monitor = nil
        endPairing()
        closeListener()
        state = .off
    }

    /// At launch: goes on if it was active.
    func resume() {
        guard isEnabled else { return }
        update()
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    /// Listens only where the user turned it on: on another network, for example a public one, the Mac has another address.
    private func update() {
        guard isEnabled, let expected = defaults.string(forKey: Self.addressKey) else { return }
        if currentAddress() == expected {
            if listener == nil { listen(on: expected) }
        } else {
            endPairing()
            closeListener()
            state = .waiting(expected: expected)
        }
    }

    private func listen(on address: String) {
        guard let ip = IPv4Address(address), let port = NWEndpoint.Port(rawValue: port) else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(ip), port: port)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else { failed("Impossibile avviare il collegamento."); return }
        state = .starting
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] new in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listener === listener else { return }
                switch new {
                case .ready:
                    if let port = listener.port, let url = URL(string: "http://\(address):\(port.rawValue)/") { self.state = .on(url) }
                    if self.devices.isEmpty { self.startPairing() }
                case .failed(let error), .waiting(let error): self.failed(error.localizedDescription)
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Chat consultabili dal telefono")
        listener.start(queue: .main)
    }

    private func failed(_ reason: String) {
        endPairing()
        closeListener()
        state = .failed(reason)
        // The port may still be held by the copy of the app that has just quit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.update() }
    }

    private func closeListener() {
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections = [:]
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    // MARK: Phones

    func startPairing() {
        guard case .on(let url) = state else { return }
        endPairing()
        let code = Self.randomKey()
        pairingCode = code
        // After "#", the part of an address that browsers never send.
        pairing = URL(string: "#\(code)", relativeTo: url)?.absoluteURL
        pairingEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled { self?.endPairing() }
        }
    }

    func endPairing() {
        pairingEnd?.cancel()
        pairingEnd = nil
        pairingCode = nil
        pairing = nil
    }

    func revoke(_ device: PhoneDevice) {
        devices.removeAll { $0.id == device.id }
        saveDevices()
    }

    private func pair(code: String, agent: String) -> Answer {
        guard let pairingCode, Self.digest(code) == Self.digest(pairingCode) else { return .error("401 Unauthorized") }
        endPairing()
        let key = Self.randomKey()
        let name = ["iPhone", "iPad", "Android", "Macintosh"].first { agent.contains($0) } ?? "Dispositivo"
        devices.append(PhoneDevice(id: UUID().uuidString, name: name == "Macintosh" ? "Mac o iPad" : name, added: .now, keyDigest: Self.digest(key)))
        saveDevices()
        return json(["key": key])
    }

    private func saveDevices() { defaults.set(try? JSONEncoder().encode(devices), forKey: Self.devicesKey) }

    private static func digest(_ key: String) -> String { Digest.hex(Data(key.utf8), bytes: 32) }

    private static func randomKey() -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(format: "%016llx", random.next() as UInt64) }.joined()
    }

    // MARK: Requests

    private func accept(_ c: NWConnection) {
        guard connections.count < Self.maxConnections else { c.cancel(); return }
        let id = ObjectIdentifier(c)
        connections[id] = c
        c.stateUpdateHandler = { [weak self] s in
            MainActor.assumeIsolated {
                switch s {
                case .failed, .cancelled: self?.connections[id] = nil
                default: break
                }
            }
        }
        c.start(queue: .main)
        read(c, Data())
        // Whoever connects and says nothing must not keep a place forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak c] in c?.cancel() }
    }

    private func read(_ c: NWConnection, _ received: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let all = received + (data ?? Data())
                if let end = all.range(of: Data("\r\n\r\n".utf8)), end.lowerBound <= Self.maxHead {
                    let request = Request(head: String(decoding: all[..<end.lowerBound], as: UTF8.self), body: Data(all[end.upperBound...]))
                    let length = Int(request.header("content-length")) ?? 0
                    guard (0...Self.maxBody).contains(length) else { self.send(.error("413 Content Too Large"), on: c); return }
                    if request.body.count >= length { Task { self.send(await self.answer(request), on: c) }; return }
                } else if all.count > Self.maxHead { c.cancel(); return }
                if isComplete || error != nil { c.cancel() } else { self.read(c, all) }
            }
        }
    }

    private struct Request {
        let method: String
        let target: String
        let body: Data
        private let lines: ArraySlice<String>

        init(head: String, body: Data) {
            let all = head.components(separatedBy: "\r\n"), first = all[0].split(separator: " ").map(String.init)
            (method, target) = first.count == 3 ? (first[0], first[1]) : ("", "")
            lines = all.dropFirst()
            self.body = body
        }

        func header(_ name: String) -> String {
            lines.first { $0.lowercased().hasPrefix(name + ":") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) } ?? ""
        }
    }

    struct Answer {
        var status = "200 OK"
        var type = "application/json"
        var body = Data()
        var isLasting = false
        static func error(_ status: String) -> Answer { Answer(status: status, type: "text/plain", body: Data(status.utf8)) }
    }

    private func send(_ a: Answer, on c: NWConnection) {
        // No outside address: text written by Claude cannot make the page contact anyone. Inline styles are needed by the formulas.
        let policy = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; font-src 'self'; connect-src 'self'; "
            + "frame-src 'self'; frame-ancestors 'self'; base-uri 'none'; form-action 'none'"
        let isText = !a.type.hasPrefix("image/") && !a.type.hasPrefix("font/")
        let head = ["HTTP/1.1 \(a.status)", "Content-Type: \(a.type)\(isText ? "; charset=utf-8" : "")", "Content-Length: \(a.body.count)", "Connection: close",
                    "Cache-Control: \(a.isLasting ? "max-age=604800" : "no-store")", "X-Content-Type-Options: nosniff", "Referrer-Policy: no-referrer",
                    "Content-Security-Policy: \(policy)"]
        c.send(content: Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8) + a.body, contentContext: .finalMessage, isComplete: true,
               completion: .contentProcessed { _ in c.cancel() })
    }

    private func answer(_ request: Request) async -> Answer {
        guard let url = URLComponents(string: request.target) else { return .error("400 Bad Request") }
        let given = request.header("authorization").split(separator: " ").last.map(String.init) ?? ""
        if request.method == "POST", url.path == "/api/pair" { return pair(code: given, agent: request.header("user-agent")) }
        // The only other thing a phone sends: code to colour, too long for an address.
        let isColouring = request.method == "POST" && url.path == "/api/tokens"
        guard request.method == "GET" || isColouring else { return .error("405 Method Not Allowed") }
        if let page = page(url.path) { return page }
        let digest = Self.digest(given)
        guard devices.contains(where: { $0.keyDigest == digest }) else { return .error("401 Unauthorized") }
        if isColouring { return await content.tokens(request.body) }
        let values = Dictionary((url.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        return await content.answer(url.path, values)
    }

    /// What holds nothing about the user: the page itself, icons and fonts.
    private func page(_ path: String) -> Answer? {
        let name = path == "/" ? "index.html" : String(path.dropFirst())
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var file: URL?
        if Self.pages.contains(name) { file = webFolder?.appendingPathComponent(name) }
        else if Self.sharedPages.contains(name) { file = webFolder?.deletingLastPathComponent().appendingPathComponent(name) }
        else if parts.count == 2, parts[1].hasSuffix(".png"), let png = PhoneIcons.png(kind: parts[0], name: String(parts[1].dropLast(4))) {
            return Answer(type: "image/png", body: png, isLasting: true)
        } else if parts.count == 2, parts[0] == "fonts", parts[1].wholeMatch(of: #/KaTeX_[A-Za-z0-9-]+\.woff2/#) != nil {
            file = webFolder?.deletingLastPathComponent().appendingPathComponent(name)
        }
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return Answer(type: Self.types[file.pathExtension] ?? "text/plain", body: data, isLasting: name.contains(".min.") || parts.count == 2)
    }

    private func json(_ value: Any) -> Answer { .json(value) }

    /// Of the Wi-Fi or of a cable; nil without a local network.
    nonisolated static func localAddress() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var found: [(name: String, address: String)] = []
        for i in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let i = i?.pointee, let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), i.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let name = String(cString: i.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard name.hasPrefix("en"), getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(cString: host)
            if !address.hasPrefix("169.254.") { found.append((name, address)) }
        }
        return found.min { $0.name.localizedStandardCompare($1.name) == .orderedAscending }?.address
    }
}

extension PhoneServer.Answer {
    static func json(_ value: Any) -> Self {
        (try? JSONSerialization.data(withJSONObject: value)).map { Self(body: $0) } ?? .error("500 Internal Server Error")
    }
}
