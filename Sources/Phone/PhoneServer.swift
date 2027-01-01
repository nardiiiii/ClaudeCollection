import Foundation
import Network

/// A linked phone. Only the digest of its key is kept, so the saved data opens nothing.
struct PhoneDevice: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let added: Date
    let keyDigest: String
    /// Missing in the phones linked before they could write: they can.
    var isReadOnly: Bool?
    var canWrite: Bool { isReadOnly != true }
    /// Linked with the iPhone app. Its key is good only on the encrypted port, and the others only on the portal: theirs travel in the clear.
    var isApp: Bool?
}

/// Shows projects, chats, files and Git to the phones linked with a QR code, as they change, and carries out what they ask through `PhoneActions`.
/// Through two doors: the portal is plain HTTP, meant for the home network and reached from outside through WireGuard, which encrypts it;
/// the port of the iPhone app is always encrypted and open on every network. See `specs/010-ios-app/contracts/phone-link.md`.
@MainActor
final class PhoneServer: ObservableObject {
    enum State: Equatable {
        case off, starting, on(URL), failed(String)
        /// The Mac has another address, or none: `expected` is the one the phones know.
        case waiting(expected: String)
    }

    enum AppState: Equatable { case off, starting, on, failed(String) }

    /// Until the app can be installed by everyone, only development builds offer its port.
    #if DEBUG
    nonisolated static let offersApp = true
    #else
    nonisolated static let offersApp = false
    #endif

    @Published private(set) var appState = AppState.off
    /// What the QR code for the app holds, while a new phone can be linked.
    @Published private(set) var appPairing: LinkCode?
    @Published private(set) var state = State.off
    @Published private(set) var devices: [PhoneDevice]
    /// What the QR code holds, while a new phone can be linked.
    @Published private(set) var pairing: URL?

    /// Always the same, so that the address saved on the phone stays valid.
    nonisolated static let standardPort: UInt16 = 47615
    private static let enabledKey = "phoneEnabled", addressKey = "phoneAddress", devicesKey = "phoneDevices", appKey = "phoneAppEnabled", noticeKey = "phoneWriteNoticeShown"

    /// The phones linked when they could only read can now write: said once.
    @Published private(set) var needsWriteNotice: Bool

    private let content: PhoneContent
    private let actions: PhoneActions
    private var streams: [ObjectIdentifier: PhoneStream] = [:]
    /// Changes at each launch, so that a page knows the outcomes it was waiting for are gone.
    private let boot = UUID().uuidString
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

    private let identityFile: URL
    private let appPort: UInt16
    private let networks: () -> [LocalNetwork]
    private var appListener: PhoneListener?
    private var appMonitor: NWPathMonitor?
    private var macKey: MacKey?
    /// The port really in use: the tests let the system choose.
    private var openAppPort: UInt16 = 0
    /// Of phones that have shown their key.
    private var appConnections: [ObjectIdentifier: NWConnection] = [:]
    /// Still to show who they are, from the oldest. They have places of their own, so that no crowd can keep the linked phones out.
    private var strangers: [NWConnection] = []
    private var appPairingEnd: Task<Void, Never>?
    private var wrongCodes = 0

    private static let maxConnections = 32, maxStreams = 8
    private static let maxStrangers = 16, maxWrongCodes = 5
    private static let maxHead = 16 * 1024, maxBody = 400 * 1024
    /// The only files served, by name, so that no path can lead elsewhere. Those of the second list are in the folder above.
    private static let pages: Set = ["index.html", "phone.css", "phone.js", "icon.png", "conversation.html", "conversation.css", "conversation.js",
                                     "mac.css", "rich.js", "host.js", "markdown-it.min.js", "purify.min.js",
                                     "live.js", "sheet.js", "compose.js", "compose.css", "files.js", "git.js", "diagram.html", "diagram.js"]
    private static let sharedPages: Set = ["katex.min.css", "katex.min.js", "mermaid.min.js"]
    private static let types = ["html": "text/html", "css": "text/css", "js": "text/javascript", "png": "image/png", "woff2": "font/woff2"]

    init(webFolder: URL? = Bundle.main.resourceURL?.appendingPathComponent("web/phone"), defaults: UserDefaults = .standard, port: UInt16 = standardPort,
         address: @escaping () -> String? = { PhoneServer.localAddress() },
         identityFile: URL = .applicationSupportDirectory.appendingPathComponent(Paths.dataFolderName).appendingPathComponent("phone-identity"),
         appPort: UInt16 = PhoneListener.standardPort, networks: @escaping () -> [LocalNetwork] = { LocalNetwork.ofThisDevice() }, source: PhoneSource) {
        self.identityFile = identityFile
        self.appPort = appPort
        self.networks = networks
        self.webFolder = webFolder
        self.defaults = defaults
        self.port = port
        currentAddress = address
        content = PhoneContent(source: source)
        actions = PhoneActions(content: content, defaults: defaults)
        let devices = defaults.data(forKey: Self.devicesKey).flatMap { try? JSONDecoder().decode([PhoneDevice].self, from: $0) } ?? []
        self.devices = devices
        needsWriteNotice = devices.contains { $0.isApp != true } && !defaults.bool(forKey: Self.noticeKey)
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
        closeListener(reason: "disabled")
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
        let parameters = NWParameters(tls: nil, tcp: PhoneListener.tcp())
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
                    if !self.devices.contains(where: { $0.isApp != true }) { self.startPairing() }
                case .failed(let error), .waiting(let error): self.failed(error.localizedDescription)
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Portale per il telefono")
        listener.start(queue: .main)
    }

    private func failed(_ reason: String) {
        endPairing()
        closeListener()
        state = .failed(reason)
        // The port may still be held by the copy of the app that has just quit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.update() }
    }

    /// With a reason, the pages are told and do not try again.
    private func closeListener(reason: String? = nil) {
        listener?.cancel()
        listener = nil
        close(connections, reason: reason)
        connections = [:]
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    /// The streams say why before they end.
    private func close(_ connections: [ObjectIdentifier: NWConnection], reason: String?) {
        for (id, c) in connections {
            guard let stream = streams.removeValue(forKey: id) else { c.cancel(); continue }
            if let reason { stream.end(reason) } else { stream.close() }
        }
    }

    // MARK: The port of the app

    var isAppEnabled: Bool { Self.offersApp && defaults.bool(forKey: Self.appKey) }

    func enableApp() {
        guard Self.offersApp else { return }
        defaults.set(true, forKey: Self.appKey)
        closeApp()
        resumeApp()
    }

    func disableApp() {
        defaults.set(false, forKey: Self.appKey)
        closeApp(reason: "disabled")
        appMonitor?.cancel()
        appMonitor = nil
        appState = .off
    }

    /// At launch too. Unlike the portal it follows the Mac on every network: phones know it by its identity.
    func resumeApp() {
        guard isAppEnabled, appListener == nil else { return }
        appState = .starting
        do {
            let (key, isNew) = try MacKey.load(from: identityFile)
            macKey = key
            if isNew, devices.contains(where: { $0.isApp == true }) {
                devices.filter { $0.isApp == true }.forEach { actions.forget($0.id) }
                devices.removeAll { $0.isApp == true }
                saveDevices()
            }
            appListener = PhoneListener(key: key, port: appPort, onReady: { [weak self] in self?.appIsReady($0) },
                                        onFailure: { [weak self] in self?.appFailed($0) }, onConnection: { [weak self] in self?.acceptStranger($0) })
        } catch { appState = .failed("Non riesco a leggere l'identità di questo Mac: \(error.localizedDescription)"); return }
        if appListener == nil { appFailed("Impossibile avviare il collegamento.") }
        guard appMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in MainActor.assumeIsolated { self?.appNetworkChanged() } }
        monitor.start(queue: .main)
        appMonitor = monitor
    }

    private func appIsReady(_ port: UInt16) {
        openAppPort = port
        appState = .on
    }

    private func appFailed(_ reason: String) {
        closeApp()
        appState = .failed(reason)
        // The port may still be held by the copy of the app that has just quit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.resumeApp() }
    }

    private func closeApp(reason: String? = nil) {
        endAppPairing()
        appListener?.close()
        appListener = nil
        close(appConnections, reason: reason)
        appConnections = [:]
        strangers.forEach { $0.cancel() }
        strangers = []
    }

    /// The code on the screen holds the address, so a new address needs a new code.
    private func appNetworkChanged() {
        if let shown = appPairing, networks().first?.address != shown.address { startAppPairing() }
    }

    /// Without a local network there is no address to put in the code.
    func startAppPairing() {
        endAppPairing()
        guard appState == .on, let key = macKey, let network = networks().first else { return }
        appPairing = LinkCode(identity: key.fingerprint, address: network.address, prefix: network.prefix, port: openAppPort, code: Self.randomKey())
        appPairingEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled { self?.endAppPairing() }
        }
    }

    func endAppPairing() {
        appPairingEnd?.cancel()
        appPairingEnd = nil
        appPairing = nil
        wrongCodes = 0
    }

    private func acceptStranger(_ c: NWConnection) {
        if strangers.count >= Self.maxStrangers { strangers.removeFirst().cancel() }
        strangers.append(c)
        let id = ObjectIdentifier(c)
        c.stateUpdateHandler = { [weak self, weak c] s in
            MainActor.assumeIsolated {
                switch s {
                case .failed, .cancelled:
                    self?.appConnections[id] = nil
                    self?.strangers.removeAll { $0 === c }
                    self?.streams[id]?.close()
                case .waiting: c?.cancel()
                default: break
                }
            }
        }
        c.start(queue: .main)
        read(c, Data(), isApp: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak c] in
            if let c, self?.strangers.contains(where: { $0 === c }) == true { c.cancel() }
        }
    }

    /// Before the body is read: whoever has no key gets the same answer whatever it asks. Nil if the request may go on.
    private func refusal(_ request: Request, on c: NWConnection) -> Answer? {
        guard request.header("host") == "mac" else { return .error("421 Misdirected Request") }
        let isPairing = request.method == "POST" && request.target == "/api/pair"
        if isPairing {
            guard let code = appPairing?.code, Self.digest(Self.key(request)) == Self.digest(code) else {
                wrongCodes += 1
                if wrongCodes >= Self.maxWrongCodes { endAppPairing() }
                return .error("401 Unauthorized")
            }
        } else if device(request, isApp: true) == nil { return .error("401 Unauthorized") }
        guard let version = Int(request.header(LinkProtocol.header.lowercased())), version >= LinkProtocol.minimum else {
            var answer = json(["protocol": LinkProtocol.current, "minimum": LinkProtocol.minimum])
            answer.status = "426 Upgrade Required"
            return answer
        }
        if !isPairing, strangers.contains(where: { $0 === c }) {
            guard appConnections.count < Self.maxConnections else { return .error("503 Service Unavailable") }
            strangers.removeAll { $0 === c }
            appConnections[ObjectIdentifier(c)] = c
            // A request that stops halfway must not keep a place forever; a stream may.
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self, weak c] in
                if let c, self?.streams[ObjectIdentifier(c)] == nil { c.cancel() }
            }
        }
        return nil
    }

    private func answerApp(_ request: Request) async -> Answer {
        guard let url = URLComponents(string: request.target) else { return .error("400 Bad Request") }
        if request.method == "POST", url.path == "/api/pair" { return pairApp(request) }
        guard let device = device(request, isApp: true) else { return .error("401 Unauthorized") } // revoked while the body arrived
        if request.method == "GET", url.path == "/api/mac" { return json(aboutMac()) }
        return await answer(request, url, device: device)
    }

    private func pairApp(_ request: Request) -> Answer {
        guard let code = appPairing?.code, Self.digest(Self.key(request)) == Self.digest(code) else { return .error("401 Unauthorized") }
        endAppPairing()
        let given = (try? JSONSerialization.jsonObject(with: request.body) as? [String: Any])?["name"] as? String ?? ""
        let name = String(String.UnicodeScalarView(given.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).prefix(40)).trimmingCharacters(in: .whitespaces)
        let key = Self.randomKey()
        devices.append(PhoneDevice(id: UUID().uuidString, name: name.isEmpty ? "iPhone" : name, added: .now, keyDigest: Self.digest(key), isApp: true))
        saveDevices()
        return json(aboutMac().merging(["key": key]) { $1 })
    }

    private func aboutMac() -> [String: Any] {
        ["protocol": LinkProtocol.current, "minimum": LinkProtocol.minimum,
         "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         "networks": networks().map { ["address": $0.address.description, "prefix": $0.prefix] as [String: Any] }]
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

    func dismissWriteNotice() {
        defaults.set(true, forKey: Self.noticeKey)
        needsWriteNotice = false
    }

    private func canWrite(_ device: String) -> Bool { devices.first { $0.id == device }?.canWrite == true }

    private func pair(code: String, agent: String) -> Answer {
        guard let pairingCode, Self.digest(code) == Self.digest(pairingCode) else { return .error("401 Unauthorized") }
        endPairing()
        dismissWriteNotice() // whoever links a phone has just read that it can write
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
                case .failed, .cancelled:
                    self?.connections[id] = nil
                    self?.streams[id]?.close()
                default: break
                }
            }
        }
        c.start(queue: .main)
        read(c, Data())
        // Whoever connects and says nothing must not keep a place forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self, weak c] in
            if let c, self?.streams[id] == nil, self?.connections[id] === c { c.cancel() }
        }
    }

    private func read(_ c: NWConnection, _ received: Data, isApp: Bool = false) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let all = received + (data ?? Data())
                if let end = all.range(of: Data("\r\n\r\n".utf8)), end.lowerBound <= Self.maxHead {
                    let request = Request(head: String(decoding: all[..<end.lowerBound], as: UTF8.self), body: Data(all[end.upperBound...]))
                    if isApp, received.range(of: Data("\r\n\r\n".utf8)) == nil, let refusal = self.refusal(request, on: c) { self.send(refusal, on: c); return }
                    let length = Int(request.header("content-length")) ?? 0
                    guard (0...Self.maxBody).contains(length) else { self.send(.error("413 Content Too Large"), on: c); return }
                    if request.body.count >= length {
                        Task {
                            if let device = self.opensStream(request, isApp: isApp) { self.open(request, device: device, on: c) }
                            else if isApp { self.send(await self.answerApp(request), on: c) }
                            else { self.send(await self.answer(request), on: c) }
                        }
                        return
                    }
                } else if all.count > Self.maxHead { c.cancel(); return }
                if isComplete || error != nil { c.cancel() } else { self.read(c, all, isApp: isApp) }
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
        /// Also for the frames of the page, which are isolated: they are nobody's, so everything is "from elsewhere".
        var isPublic = false
        static func error(_ status: String) -> Answer { Answer(status: status, type: "text/plain", body: Data(status.utf8)) }
    }

    private func send(_ a: Answer, on c: NWConnection) {
        // No outside address: text written by Claude cannot make the page contact anyone. Inline styles are needed by the formulas.
        let policy = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; font-src 'self'; connect-src 'self'; "
            + "frame-src 'self'; frame-ancestors 'self'; base-uri 'none'; form-action 'none'"
        let isText = !a.type.hasPrefix("image/") && !a.type.hasPrefix("font/")
        let head = ["HTTP/1.1 \(a.status)", "Content-Type: \(a.type)\(isText ? "; charset=utf-8" : "")", "Content-Length: \(a.body.count)", "Connection: close",
                    "Cache-Control: \(a.isLasting ? "max-age=604800" : "no-store")", "X-Content-Type-Options: nosniff", "Referrer-Policy: no-referrer",
                    "Content-Security-Policy: \(policy)"] + (a.isPublic ? ["Access-Control-Allow-Origin: *"] : [])
        c.send(content: Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8) + a.body, contentContext: .finalMessage, isComplete: true,
               completion: .contentProcessed { _ in c.cancel() })
    }

    private func answer(_ request: Request) async -> Answer {
        guard let url = URLComponents(string: request.target) else { return .error("400 Bad Request") }
        guard isForUs(request) else { return .error("421 Misdirected Request") }
        let given = Self.key(request)
        if request.method == "POST", url.path == "/api/pair" { return pair(code: given, agent: request.header("user-agent")) }
        guard request.method == "GET" || Self.posts.contains(url.path) else { return .error("405 Method Not Allowed") }
        if request.method == "GET", let page = page(url.path) { return page }
        guard let device = device(request) else { return .error("401 Unauthorized") }
        return await answer(request, url, device: device)
    }

    private static let posts: Set = ["/api/tokens", "/api/action"]

    /// What a linked phone may ask, whatever door it came from.
    private func answer(_ request: Request, _ url: URLComponents, device: String) async -> Answer {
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

    private func device(_ request: Request, isApp: Bool = false) -> String? {
        let digest = Self.digest(Self.key(request))
        return devices.first { $0.keyDigest == digest && ($0.isApp == true) == isApp }?.id
    }

    /// A site can give its own name the address of this Mac, and its pages would then be taken for ours.
    private func isForUs(_ request: Request) -> Bool {
        guard case .on(let url) = state, let host = url.host, let port = url.port else { return false }
        return request.header("host") == "\(host):\(port)" || port == 80 && request.header("host") == host
    }

    // MARK: Streams

    /// The phone that asks for the news, if that is what the request is; every other one gets a plain answer, refusals included.
    private func opensStream(_ request: Request, isApp: Bool) -> String? {
        guard request.method == "GET", URLComponents(string: request.target)?.path == "/api/live", isApp || isForUs(request) else { return nil }
        return device(request, isApp: isApp)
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
        let head = ["HTTP/1.1 200 OK", "Content-Type: text/event-stream; charset=utf-8", "Connection: close", "Cache-Control: no-store", "X-Content-Type-Options: nosniff",
                    "Referrer-Policy: no-referrer"]
        c.send(content: Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8), completion: .idempotent)
        let stream = PhoneStream(device: device, write: { [weak c] data, done in
            c?.send(content: data, completion: .contentProcessed { error in
                MainActor.assumeIsolated { if error == nil { done() } else { c?.cancel() } }
            })
        }, onClose: { [weak self, weak c] in
            c?.cancel()
            let current = self?.connections[id] ?? self?.appConnections[id]
            if current == nil || current === c { self?.streams[id] = nil }
        })
        streams[id] = stream
        // The page says nothing more: whatever arrives, or the end, only tells that it left.
        func listen() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, isComplete, error in
                MainActor.assumeIsolated { if isComplete || error != nil { c.cancel() } else { listen() } }
            }
        }
        listen()
        stream.start(feeds, hello: ["canWrite": canWrite(device), "boot": boot, "now": EngineMessages.date(.now)])
    }

    /// What holds nothing about the user: the page itself, icons and fonts.
    private func page(_ path: String) -> Answer? {
        let name = path == "/" ? "index.html" : String(path.dropFirst())
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var file: URL?
        if Self.pages.contains(name) { file = webFolder?.appendingPathComponent(name) }
        else if Self.sharedPages.contains(name) { file = webFolder?.deletingLastPathComponent().appendingPathComponent(name) }
        else if parts.count == 2, parts[1].hasSuffix(".png"), let png = PhoneIcons.png(kind: parts[0], name: String(parts[1].dropLast(4))) {
            return Answer(type: "image/png", body: png, isLasting: true, isPublic: true)
        } else if parts.count == 2, parts[0] == "fonts", parts[1].wholeMatch(of: #/KaTeX_[A-Za-z0-9-]+\.woff2/#) != nil {
            file = webFolder?.deletingLastPathComponent().appendingPathComponent(name)
        }
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return Answer(type: Self.types[file.pathExtension] ?? "text/plain", body: data, isLasting: name.contains(".min.") || parts.count == 2, isPublic: true)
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
