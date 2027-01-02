import Foundation
import Network
import SystemConfiguration

/// A linked phone. Only the digest of its key is kept, so the saved data opens nothing.
struct PhoneDevice: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let added: Date
    let keyDigest: String
    /// Missing in the phones linked before they could write: they can.
    var isReadOnly: Bool?
    var canWrite: Bool { isReadOnly != true }
    /// Missing in the phones linked to the old portal in the browser. Their keys travelled in the clear, so they are never good again.
    var isApp: Bool?
}

/// Shows projects, chats, files and Git to the phones linked with a QR code, as they change, and carries out what they ask through `PhoneActions`.
/// Only for the iPhone app: always encrypted, on every network of the Mac. See `specs/010-ios-app/contracts/phone-link.md`.
@MainActor
final class PhoneServer: ObservableObject {
    enum State: Equatable { case off, starting, on, failed(String) }

    @Published private(set) var state = State.off
    @Published private(set) var devices: [PhoneDevice]
    /// What the QR code holds, while a new phone can be linked.
    @Published private(set) var pairing: LinkCode?
    /// There were phones linked to the portal in the browser, which is no more: said once.
    @Published private(set) var wasReplaced: Bool

    private static let enabledKey = "phoneAppEnabled", devicesKey = "phoneDevices", replacedKey = "phoneReplacedNotice"

    private let content: PhoneContent
    private let actions: PhoneActions
    private var streams: [ObjectIdentifier: PhoneStream] = [:]
    /// Someone is looking: a phone closes its stream as soon as the app is no longer in front.
    var isWatched: Bool { !streams.isEmpty }
    var onWatched: () -> Void = {}
    /// Changes at each launch, so that a page knows the outcomes it was waiting for are gone.
    private let boot = UUID().uuidString
    private let defaults: UserDefaults
    private let identityFile: URL
    private let port: UInt16
    private let networks: () -> [LocalNetwork]
    private var listener: PhoneListener?
    private var monitor: NWPathMonitor?
    private var macKey: MacKey?
    /// The port really in use: the tests let the system choose.
    private var openPort: UInt16 = 0
    /// Of phones that have shown their key.
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    /// When a file on its way last moved forward.
    private var progress: [ObjectIdentifier: ContinuousClock.Instant] = [:]
    /// Still to show who they are, from the oldest. They have places of their own, so that no crowd can keep the linked phones out.
    private var strangers: [NWConnection] = []
    private var pairingEnd: Task<Void, Never>?
    private var wrongCodes = 0

    private static let maxConnections = 32, maxStreams = 8
    private static let maxStrangers = 16, maxWrongCodes = 5
    private static let maxHead = 16 * 1024, maxBody = 400 * 1024

    init(defaults: UserDefaults = .standard,
         identityFile: URL = .applicationSupportDirectory.appendingPathComponent(Paths.dataFolderName).appendingPathComponent("phone-identity"),
         port: UInt16 = PhoneListener.standardPort, networks: @escaping () -> [LocalNetwork] = { LocalNetwork.ofThisDevice() }, source: PhoneSource,
         uploads: PhoneUploads? = nil) {
        self.identityFile = identityFile
        self.port = port
        self.networks = networks
        self.defaults = defaults
        content = PhoneContent(source: source)
        actions = PhoneActions(content: content, defaults: defaults, uploads: uploads)
        let saved = defaults.data(forKey: Self.devicesKey).flatMap { try? JSONDecoder().decode([PhoneDevice].self, from: $0) } ?? []
        let good = saved.filter { $0.isApp == true }
        // The access stays off: it reaches more networks than the portal did, so the user turns it on.
        if good.count < saved.count {
            defaults.set(true, forKey: Self.replacedKey)
            defaults.set(try? JSONEncoder().encode(good), forKey: Self.devicesKey)
        }
        devices = good
        ["phoneEnabled", "phoneAddress", "phoneWriteNoticeShown"].forEach(defaults.removeObject)
        wasReplaced = defaults.bool(forKey: Self.replacedKey)
        saved.filter { $0.isApp != true }.forEach { actions.forget($0.id) }
    }

    func dismissReplaced() {
        defaults.removeObject(forKey: Self.replacedKey)
        wasReplaced = false
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledKey) }

    func enable() {
        defaults.set(true, forKey: Self.enabledKey)
        close()
        resume()
    }

    func disable() {
        defaults.set(false, forKey: Self.enabledKey)
        close(reason: "disabled")
        monitor?.cancel()
        monitor = nil
        state = .off
    }

    /// At launch too. It follows the Mac on every network: phones know it by its identity.
    func resume() {
        guard isEnabled, listener == nil else { return }
        state = .starting
        do {
            let (key, isNew) = try MacKey.load(from: identityFile)
            macKey = key
            if isNew, !devices.isEmpty { // they would not recognise this Mac any more
                devices.forEach { actions.forget($0.id) }
                devices = []
                saveDevices()
            }
            listener = PhoneListener(key: key, port: port, onReady: { [weak self] in self?.isReady($0) },
                                     onFailure: { [weak self] in self?.failed($0) }, onConnection: { [weak self] in self?.accept($0) })
        } catch { state = .failed("Non riesco a leggere l'identità di questo Mac: \(error.localizedDescription)"); return }
        if listener == nil { failed("Impossibile avviare il collegamento.") }
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in MainActor.assumeIsolated { self?.networkChanged() } }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    private func isReady(_ port: UInt16) {
        openPort = port
        state = .on
    }

    private func failed(_ reason: String) {
        close()
        state = .failed(reason)
        // The port may still be held by the copy of the app that has just quit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.resume() }
    }

    private func close(reason: String? = nil) {
        endPairing()
        listener?.close()
        listener = nil
        close(connections, reason: reason)
        connections = [:]
        strangers.forEach { $0.cancel() }
        strangers = []
    }

    /// The streams say why before they end.
    private func close(_ connections: [ObjectIdentifier: NWConnection], reason: String?) {
        for (id, c) in connections {
            guard let stream = streams.removeValue(forKey: id) else { c.cancel(); continue }
            if let reason { stream.end(reason) } else { stream.close() }
        }
    }

    /// The code on the screen holds the address, so a new address needs a new code.
    private func networkChanged() {
        if let shown = pairing, networks().first?.address != shown.address { startPairing() }
    }

    /// Without a local network there is no address to put in the code.
    func startPairing() {
        endPairing()
        guard state == .on, let key = macKey, let network = networks().first else { return }
        pairing = LinkCode(identity: key.fingerprint, address: network.address, prefix: network.prefix, port: openPort, code: Self.randomKey())
        pairingEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled { self?.endPairing() }
        }
    }

    func endPairing() {
        pairingEnd?.cancel()
        pairingEnd = nil
        pairing = nil
        wrongCodes = 0
    }

    private func accept(_ c: NWConnection) {
        if strangers.count >= Self.maxStrangers { strangers.removeFirst().cancel() }
        strangers.append(c)
        let id = ObjectIdentifier(c)
        c.stateUpdateHandler = { [weak self, weak c] s in
            MainActor.assumeIsolated {
                switch s {
                case .failed, .cancelled:
                    self?.connections[id] = nil
                    self?.progress[id] = nil
                    self?.strangers.removeAll { $0 === c }
                    self?.streams[id]?.close()
                case .waiting: c?.cancel()
                default: break
                }
            }
        }
        c.start(queue: .main)
        read(c, Data())
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak c] in
            if let c, self?.strangers.contains(where: { $0 === c }) == true { c.cancel() }
        }
    }

    /// Before the body is read: whoever has no key gets the same answer whatever it asks. Nil if the request may go on.
    private func refusal(_ request: Request, on c: NWConnection) -> Answer? {
        guard request.header("host") == "mac" else { return .error("421 Misdirected Request") }
        let isPairing = request.method == "POST" && request.target == "/api/pair"
        if isPairing {
            guard let code = pairing?.code, Self.digest(Self.key(request)) == Self.digest(code) else {
                wrongCodes += 1
                if wrongCodes >= Self.maxWrongCodes { endPairing() }
                return .error("401 Unauthorized")
            }
        } else if device(request) == nil { return .error("401 Unauthorized") }
        guard let version = Int(request.header(LinkProtocol.header.lowercased())), version >= LinkProtocol.minimum else {
            var answer = json(["protocol": LinkProtocol.current, "minimum": LinkProtocol.minimum])
            answer.status = "426 Upgrade Required"
            return answer
        }
        if !isPairing, strangers.contains(where: { $0 === c }) {
            guard connections.count < Self.maxConnections else { return .error("503 Service Unavailable") }
            strangers.removeAll { $0 === c }
            connections[ObjectIdentifier(c)] = c
            // A request that stops halfway must not keep a place forever; a stream may.
            expire(c, in: 60)
        }
        return nil
    }

    /// A file may take its time, as long as it moves forward.
    private func expire(_ c: NWConnection, in seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self, weak c] in
            guard let self, let c, streams[ObjectIdentifier(c)] == nil else { return }
            let quiet = progress[ObjectIdentifier(c)].map { (ContinuousClock.now - $0) / .seconds(1) } ?? 60
            if quiet < 60 { expire(c, in: 60 - quiet) } else { c.cancel() }
        }
    }

    private func answer(_ request: Request) async -> Answer {
        guard let url = URLComponents(string: request.target) else { return .error("400 Bad Request") }
        if request.method == "POST", url.path == "/api/pair" { return pair(request) }
        guard let device = device(request) else { return .error("401 Unauthorized") } // revoked while the body arrived
        if request.method == "GET", url.path == "/api/mac" { return json(aboutMac()) }
        return await answer(request, url, device: device)
    }

    private func pair(_ request: Request) -> Answer {
        guard let code = pairing?.code, Self.digest(Self.key(request)) == Self.digest(code) else { return .error("401 Unauthorized") }
        endPairing()
        let given = (try? JSONSerialization.jsonObject(with: request.body) as? [String: Any])?["name"] as? String ?? ""
        let name = String(String.UnicodeScalarView(given.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).prefix(40)).trimmingCharacters(in: .whitespaces)
        let key = Self.randomKey()
        devices.append(PhoneDevice(id: UUID().uuidString, name: name.isEmpty ? "iPhone" : name, added: .now, keyDigest: Self.digest(key), isApp: true))
        saveDevices()
        return json(aboutMac().merging(["key": key]) { $1 })
    }

    /// What a chat has to tell reaches the phones too.
    func happened(_ event: LiveChat.Event, in chat: LiveChat) {
        content.attention.happened(event, in: chat)
        content.attention.forget(except: content.source.openChats)
    }

    /// What this version can do for the phones: the app hides the rest, or asks to update the Mac.
    private static let features = ["openChats", "attention", "attachments", "commands", "gitActions", "projects", "download"]

    private func aboutMac() -> [String: Any] {
        ["name": SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac", "features": Self.features,
         "protocol": LinkProtocol.current, "minimum": LinkProtocol.minimum,
         "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         "networks": networks().map { ["address": $0.address.description, "prefix": $0.prefix] as [String: Any] }]
    }

    // MARK: Phones

    func revoke(_ device: PhoneDevice) {
        devices.removeAll { $0.id == device.id }
        saveDevices()
        actions.forget(device.id)
        for stream in streams.values where stream.device == device.id { stream.end("revoked") }
    }

    /// Holds at once, also for what the phone is sending.
    func setWriting(_ canWrite: Bool, for device: PhoneDevice) {
        guard let i = devices.firstIndex(where: { $0.id == device.id }) else { return }
        devices[i].isReadOnly = canWrite ? nil : true
        saveDevices()
        for stream in streams.values where stream.device == device.id { stream.emit("access", ["canWrite": canWrite]) }
    }

    private func canWrite(_ device: String) -> Bool { devices.first { $0.id == device }?.canWrite == true }

    private func saveDevices() { defaults.set(try? JSONEncoder().encode(devices), forKey: Self.devicesKey) }

    private static func digest(_ key: String) -> String { Digest.hex(Data(key.utf8), bytes: 32) }

    private static func randomKey() -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(format: "%016llx", random.next() as UInt64) }.joined()
    }

    // MARK: Requests

    private func read(_ c: NWConnection, _ received: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let all = received + (data ?? Data())
                if let end = all.range(of: Data("\r\n\r\n".utf8)), end.lowerBound <= Self.maxHead {
                    let request = Request(head: String(decoding: all[..<end.lowerBound], as: UTF8.self), body: Data(all[end.upperBound...]))
                    if let refusal = self.refusal(request, on: c) { self.send(refusal, on: c); return }
                    let length = Int(request.header("content-length")) ?? 0
                    guard length >= 0 else { self.send(.error("400 Bad Request"), on: c); return }
                    if let refusal = self.refusal(request, length: length) { self.send(refusal, on: c); return }
                    self.readBody(c, request, length, isOver: isComplete || error != nil)
                    return
                } else if all.count > Self.maxHead { c.cancel(); return }
                if isComplete || error != nil { c.cancel() } else { self.read(c, all) }
            }
        }
    }

    /// The requests with a file have limits of their own. All are checked before the body is read.
    private func refusal(_ request: Request, length: Int) -> Answer? {
        guard request.isAttachment else { return length <= Self.maxBody ? nil : .error("413 Content Too Large") }
        guard let device = device(request), canWrite(device) else { return .error("403 Forbidden") }
        guard let piece = piece(request) else { return .error("400 Bad Request") }
        return actions.uploads.refusal(piece, length: length, device: device)
    }

    private func piece(_ request: Request) -> PhoneUploads.Piece? { URLComponents(string: request.target).flatMap { PhoneUploads.Piece(Self.values($0)) } }

    private func readBody(_ c: NWConnection, _ request: Request, _ length: Int, isOver: Bool) {
        if request.isAttachment { progress[ObjectIdentifier(c)] = .now }
        if request.body.count >= length {
            Task {
                if let device = self.opensStream(request) { self.open(request, device: device, on: c) }
                else { self.send(await self.answer(request), on: c) }
            }
            return
        }
        if isOver { c.cancel(); return }
        c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                var request = request
                request.body += data ?? Data()
                self?.readBody(c, request, length, isOver: isComplete || error != nil)
            }
        }
    }

    private struct Request {
        let method: String
        let target: String
        var body: Data
        private let lines: ArraySlice<String>

        init(head: String, body: Data) {
            let all = head.components(separatedBy: "\r\n"), first = all[0].split(separator: " ").map(String.init)
            (method, target) = first.count == 3 ? (first[0], first[1]) : ("", "")
            lines = all.dropFirst()
            self.body = body
        }

        var isAttachment: Bool { method == "POST" && target.hasPrefix("/api/attachment?") }

        func header(_ name: String) -> String {
            lines.first { $0.lowercased().hasPrefix(name + ":") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) } ?? ""
        }
    }

    struct Answer {
        var status = "200 OK"
        var type = "application/json"
        var body = Data()
        /// Sent after `body` a piece at a time, as long as it was when opened: it may be larger than the memory.
        var file: (handle: FileHandle, size: Int)?
        static func error(_ status: String) -> Answer { Answer(status: status, type: "text/plain", body: Data(status.utf8)) }
    }

    private func send(_ a: Answer, on c: NWConnection) {
        let isText = !a.type.hasPrefix("image/") && a.file == nil
        let head = ["HTTP/1.1 \(a.status)", "Content-Type: \(a.type)\(isText ? "; charset=utf-8" : "")", "Content-Length: \(a.file?.size ?? a.body.count)", "Connection: close",
                    "Cache-Control: no-store"]
        if let (handle, size) = a.file {
            progress[ObjectIdentifier(c)] = .now
            return send(Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8), then: size, of: handle, on: c)
        }
        c.send(content: Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8) + a.body, contentContext: .finalMessage, isComplete: true,
               completion: .contentProcessed { _ in c.cancel() })
    }

    /// The next piece is read only once the last one has left.
    private func send(_ piece: Data, then left: Int, of file: FileHandle, on c: NWConnection) {
        // Each piece is complete by itself, or the final one would wait for the others forever.
        c.send(content: piece, contentContext: left == 0 ? .finalMessage : .defaultMessage, isComplete: true, completion: .contentProcessed { [weak self, weak c] error in
            MainActor.assumeIsolated {
                guard let self, let c else { return }
                guard error == nil, left > 0 else { c.cancel(); return }
                self.progress[ObjectIdentifier(c)] = .now
                Task {
                    let next = await Task.detached { try? file.read(upToCount: min(left, 256 * 1024)) }.value
                    // Shorter than announced: the phone must see that it is not whole.
                    guard let next, !next.isEmpty else { c.cancel(); return }
                    self.send(next, then: left - next.count, of: file, on: c)
                }
            }
        })
    }

    /// What a linked phone may ask.
    private func answer(_ request: Request, _ url: URLComponents, device: String) async -> Answer {
        if request.isAttachment {
            guard canWrite(device) else { return .error("403 Forbidden") } // the permission may have gone while the body arrived
            return piece(request).map { actions.uploads.receive($0, request.body, device: device) } ?? .error("400 Bad Request")
        }
        // Code to colour is too long for an address.
        let isColouring = request.method == "POST" && url.path == "/api/tokens", isActing = request.method == "POST" && url.path == "/api/action"
        guard request.method == "GET" || isColouring || isActing else { return .error("405 Method Not Allowed") }
        if isColouring { return await content.tokens(request.body) }
        if isActing {
            guard request.header("content-type").lowercased().hasPrefix("application/json") else { return .error("415 Unsupported Media Type") }
            return await actions.perform(request.body, device: device) { [weak self] in self?.canWrite(device) == true }
        }
        let values = Self.values(url)
        if url.path == "/api/action" { return actions.outcome(values["id"] ?? "", device: device) }
        return await content.answer(url.path, values)
    }

    private static func key(_ request: Request) -> String { request.header("authorization").split(separator: " ").last.map(String.init) ?? "" }

    private static func values(_ url: URLComponents) -> [String: String] { Dictionary((url.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 } }

    private func device(_ request: Request) -> String? {
        let digest = Self.digest(Self.key(request))
        return devices.first { $0.keyDigest == digest }?.id
    }

    // MARK: Streams

    /// The phone that asks for the news, if that is what the request is; every other one gets a plain answer, refusals included.
    private func opensStream(_ request: Request) -> String? {
        guard request.method == "GET", URLComponents(string: request.target)?.path == "/api/live" else { return nil }
        return device(request)
    }

    private func open(_ request: Request, device: String, on c: NWConnection) {
        guard let url = URLComponents(string: request.target), let feeds = content.feeds(Self.values(url)) else { return send(.error("404 Not Found"), on: c) }
        if streams.count >= Self.maxStreams {
            guard let oldest = streams.filter({ $0.value.device == device }).min(by: { $0.value.opened < $1.value.opened }) else {
                return send(.error("503 Service Unavailable"), on: c)
            }
            streams[oldest.key] = nil
            oldest.value.end("replaced")
        }
        let id = ObjectIdentifier(c)
        let head = ["HTTP/1.1 200 OK", "Content-Type: text/event-stream; charset=utf-8", "Connection: close", "Cache-Control: no-store"]
        c.send(content: Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8), completion: .idempotent)
        let stream = PhoneStream(device: device, write: { [weak c] data, done in
            c?.send(content: data, completion: .contentProcessed { error in
                MainActor.assumeIsolated { if error == nil { done() } else { c?.cancel() } }
            })
        }, onClose: { [weak self, weak c] in
            c?.cancel()
            let current = self?.connections[id]
            if current == nil || current === c { self?.streams[id] = nil }
        })
        streams[id] = stream
        defer { onWatched() }
        // The page says nothing more: whatever arrives, or the end, only tells that it left.
        func listen() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, isComplete, error in
                MainActor.assumeIsolated { if isComplete || error != nil { c.cancel() } else { listen() } }
            }
        }
        listen()
        stream.start(feeds, hello: ["canWrite": canWrite(device), "boot": boot, "now": EngineMessages.date(.now)])
    }

    private func json(_ value: Any) -> Answer { .json(value) }
}

extension PhoneServer.Answer {
    static func json(_ value: Any) -> Self {
        (try? JSONSerialization.data(withJSONObject: value)).map { Self(body: $0) } ?? .error("500 Internal Server Error")
    }
}
