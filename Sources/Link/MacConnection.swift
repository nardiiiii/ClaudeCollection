import Foundation
import Network
import Security

/// Where a Mac may be, and the identity it must prove to have.
struct MacHost: Equatable {
    var address: IPv4
    var port: UInt16
    var identity: Data
}

enum LinkFailure: Error, Equatable {
    /// Someone answered, but not the user's Mac. Nothing was sent.
    case stranger
    /// Nobody answered in time.
    case silent
    /// iOS does not let the app reach the local network.
    case denied
    /// The link fell after the Mac had been recognised.
    case broken
}

struct MacRequest {
    var method = "GET"
    /// Path and query, already encoded.
    var target: String
    /// Of the phone, or the code while linking.
    var key: String
    var headers: [String: String] = [:]
    var body = Data()
    var version = LinkProtocol.current
}

/// One request to the Mac. Whoever answers must first prove to be that Mac: until then not a byte of the request leaves.
/// The only way the app talks to anyone, so there is no road around the check.
final class MacConnection: @unchecked Sendable {
    struct Head { let status: Int; let type: String; var length: Int? }

    private let connection: NWConnection
    /// Everything below is touched only here.
    private let queue = DispatchQueue(label: "mac-connection")
    private var opening: CheckedContinuation<Void, Error>?
    private var isOver = false
    private var received = Data()
    /// Nil if the answer lasts until the Mac closes, as the stream of the news does.
    private var remaining: Int?

    convenience init(_ host: MacHost) { self.init(address: host.address, port: host.port, identities: [host.identity]) }

    /// Any of `identities` is good: a search looks for several Macs at once. Which one answered is in `found`.
    init(address: IPv4, port: UInt16, identities: Set<Data>) {
        let tls = NWProtocolTLS.Options(), options = tls.securityProtocolOptions
        let seen = Verdict()
        verdict = seen
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        // A resumed session shows no certificate: every link proves who it is.
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_verify_block(options, { _, trust, answer in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            let who = chain?.first.flatMap(MacIdentity.fingerprint(of:)).flatMap { identities.contains($0) ? $0 : nil }
            if who == nil { seen.isStranger = true }
            seen.found = who
            answer(who != nil)
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        (tcp.keepaliveIdle, tcp.keepaliveInterval, tcp.keepaliveCount) = (10, 5, 3)
        connection = NWConnection(host: NWEndpoint.Host(address.description), port: NWEndpoint.Port(rawValue: port) ?? 1, using: NWParameters(tls: tls, tcp: tcp))
    }

    /// Written by the check of the certificate, which cannot reach `self` while it is being made. Same queue.
    private final class Verdict: @unchecked Sendable { var isStranger = false; var found: Data? }
    private let verdict: Verdict

    deinit { connection.cancel() }

    func cancel() {
        queue.async { [self] in
            settle(.silent)
            isOver = true
            connection.cancel()
        }
    }

    /// Returns only once the other side has proved to be the Mac.
    func open(within seconds: TimeInterval) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    guard !isOver else { c.resume(throwing: LinkFailure.silent); return }
                    opening = c
                    connection.stateUpdateHandler = { [weak self] in self?.changed($0) }
                    connection.start(queue: queue)
                    queue.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.settle(.silent) }
                }
            }
        } onCancel: { cancel() }
    }

    private func changed(_ state: NWConnection.State) {
        switch state {
        case .ready: settle(nil)
        case .waiting(let error), .failed(let error):
            if connection.currentPath?.unsatisfiedReason == .localNetworkDenied { settle(.denied) }
            else if verdict.isStranger { settle(.stranger) }
            else if case .tls = error { settle(.stranger) }
            // Without a network the system waits for one: the finder decides when to try again.
            else { settle(.silent) }
        case .cancelled: settle(.silent)
        default: break
        }
    }

    /// The first outcome counts.
    private func settle(_ failure: LinkFailure?) {
        guard let c = opening else { return }
        opening = nil
        if let failure {
            isOver = true
            connection.cancel()
            c.resume(throwing: failure)
        } else { c.resume() }
    }

    func send(_ r: MacRequest) async throws -> Head {
        var lines = ["\(r.method) \(r.target) HTTP/1.1", "Host: mac", "Connection: close", "Authorization: Bearer \(r.key)", "\(LinkProtocol.header): \(r.version)"]
        lines += r.headers.map { "\($0.key): \($0.value)" }
        if !r.body.isEmpty || r.method == "POST" { lines.append("Content-Length: \(r.body.count)") }
        // A line break in a value would add lines of its own.
        guard lines.allSatisfy({ !$0.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } }), !r.target.contains(" ") else { throw LinkFailure.broken }
        let data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + r.body
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                connection.send(content: data, completion: .contentProcessed { if $0 == nil { c.resume() } else { c.resume(throwing: LinkFailure.broken) } })
            }
        } onCancel: { cancel() }
        return try await head()
    }

    private func head() async throws -> Head {
        while true {
            if let end = received.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: received[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                received = Data(received[end.upperBound...])
                let first = lines[0].split(separator: " ")
                guard first.count >= 2, first[0].hasPrefix("HTTP/1."), let status = Int(first[1]) else { throw LinkFailure.broken }
                func value(_ name: String) -> String? {
                    lines.dropFirst().first { $0.lowercased().hasPrefix(name + ":") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
                }
                remaining = value("content-length").flatMap(Int.init)
                return Head(status: status, type: value("content-type") ?? "application/octet-stream", length: remaining)
            }
            guard received.count < 32 * 1024, let more = try await receive() else { throw LinkFailure.broken }
            received += more
        }
    }

    /// The next piece of the answer as soon as it arrives; nil at the end.
    func next() async throws -> Data? {
        if remaining == 0 { return nil }
        var piece = received
        received = Data()
        if piece.isEmpty {
            guard let more = try await receive() else {
                if remaining == nil { return nil }
                throw LinkFailure.broken // less than announced
            }
            piece = more
        }
        if let left = remaining {
            piece = piece.prefix(left)
            remaining = left - piece.count
        }
        return piece
    }

    private func receive() async throws -> Data? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Data?, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, _ in
                    if let data, !data.isEmpty { c.resume(returning: data) }
                    else if isComplete { c.resume(returning: nil) }
                    else { c.resume(throwing: LinkFailure.broken) }
                }
            }
        } onCancel: { cancel() }
    }

    /// A short question with its whole answer. `silence` is how long to wait without hearing anything, once connected.
    static func ask(_ host: MacHost, _ request: MacRequest, within seconds: TimeInterval, silence: TimeInterval = 10, atMost maximum: Int = 1 << 20) async throws -> (status: Int, body: Data) {
        var body = Data()
        let head = try await receive(host, request, within: seconds, silence: silence) { _, piece in
            body += piece
            guard body.count <= maximum else { throw LinkFailure.broken }
        }
        return (head.status, body)
    }

    /// An answer too large for the memory, written to a new file as it arrives. Nothing is written if the Mac refuses; the caller
    /// deletes what is left of an answer cut halfway. `progress` goes from 0 to 1.
    static func download(_ host: MacHost, _ request: MacRequest, to file: URL, within seconds: TimeInterval, silence: TimeInterval,
                         progress: @Sendable (Double) -> Void) async throws -> Int {
        var handle: FileHandle?, written = 0, told = 0.0
        defer { try? handle?.close() }
        let head = try await receive(host, request, within: seconds, silence: silence) { head, piece in
            guard head.status == 200 else { return }
            if handle == nil { handle = try create(file) }
            try handle?.write(contentsOf: piece)
            written += piece.count
            let part = Double(written) / Double(max(head.length ?? 0, written))
            if part - told >= 0.01 || part == 1 { told = part; progress(part) }
        }
        if head.status == 200, handle == nil { handle = try create(file) } // an empty file
        return head.status
    }

    private static func create(_ file: URL) throws -> FileHandle {
        try Data().write(to: file, options: [.withoutOverwriting, .completeFileProtectionUnlessOpen])
        return try FileHandle(forWritingTo: file)
    }

    private static func receive(_ host: MacHost, _ request: MacRequest, within seconds: TimeInterval, silence: TimeInterval,
                                each: (Head, Data) throws -> Void) async throws -> Head {
        let c = MacConnection(host)
        defer { c.cancel() }
        try await c.open(within: seconds)
        // The Mac may stop answering halfway; a long answer may take its time, as long as it goes on.
        func patience() -> Task<Void, Error> { Task { try await Task.sleep(for: .seconds(silence)); c.cancel() } }
        var limit = patience()
        defer { limit.cancel() }
        let head = try await c.send(request)
        while let piece = try await c.next() {
            limit.cancel()
            limit = patience()
            try each(head, piece)
        }
        return head
    }

    /// Whether the Mac is at that address. Nothing is sent: proving who it is is enough.
    static func probe(_ host: MacHost, within seconds: TimeInterval) async -> LinkFailure? {
        let c = MacConnection(host)
        defer { c.cancel() }
        do { try await c.open(within: seconds); return nil } catch { return error as? LinkFailure ?? .silent }
    }

    /// Which of several Macs is at that address. Nothing is sent, so none of them learns about the others.
    static func probe(_ address: IPv4, port: UInt16, identities: Set<Data>, within seconds: TimeInterval) async -> Result<Data, LinkFailure> {
        let c = MacConnection(address: address, port: port, identities: identities)
        defer { c.cancel() }
        do {
            try await c.open(within: seconds)
            return c.verdictFound.map(Result.success) ?? .failure(.stranger)
        } catch { return .failure(error as? LinkFailure ?? .silent) }
    }

    private var verdictFound: Data? { queue.sync { verdict.found } }
}
