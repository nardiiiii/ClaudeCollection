import Foundation

/// One piece of news from a Mac.
struct LiveEvent: @unchecked Sendable { // `data` is only read
    /// Empty for a beat, which only says that the link holds.
    let name: String
    let data: JSONObject
    /// The items of a conversation, already read: a long one would stop the interface.
    let items: [RemoteItem]

    init(name: String, data: JSONObject = [:]) {
        (self.name, self.data) = (name, data)
        items = (name == "chat.snapshot" ? data.list("items") : name == "chat.items" ? data.list("set") : []).map(RemoteItem.init)
    }
}

/// The stream of the news: specs/009-phone-live/contracts/live-stream.md.
enum LiveFeed {
    enum Failure: Error { case status(Int), silent }

    /// The Mac beats every 5 seconds: after this long without a word the link is given up.
    static let silence = Duration.seconds(12)

    static func events(from host: MacHost, key: String, target: String, silence: Duration = silence) -> AsyncThrowingStream<LiveEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let connection = MacConnection(host)
                defer { connection.cancel() }
                let heard = Heard()
                let watchdog = Task {
                    while true {
                        try await Task.sleep(for: .seconds(1))
                        if heard.age > silence { heard.isSilent = true; connection.cancel(); return }
                    }
                }
                defer { watchdog.cancel() }
                do {
                    try await connection.open(within: 5)
                    let head = try await connection.send(MacRequest(target: target, key: key, headers: ["Accept": "text/event-stream"]))
                    guard head.status == 200 else { throw Failure.status(head.status) }
                    var reader = EventReader()
                    while let piece = try await connection.next() {
                        heard.now()
                        for event in reader.read(piece) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: heard.isSilent ? Failure.silent : error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var last = ContinuousClock.now, silent = false
        var age: Duration { lock.withLock { ContinuousClock.now - last } }
        var isSilent: Bool { get { lock.withLock { silent } } set { lock.withLock { silent = newValue } } }
        func now() { lock.withLock { last = .now } }
    }
}

/// Puts the events back together from the pieces of the stream.
struct EventReader {
    private var buffer = Data()
    /// Up to here there is no end of an event.
    private var searched = 0
    private static let end = Data("\n\n".utf8)

    mutating func read(_ piece: Data) -> [LiveEvent] {
        buffer += piece
        var events: [LiveEvent] = [], start = 0
        while let found = buffer.range(of: Self.end, in: max(start, searched)..<buffer.count) {
            if let event = Self.event(buffer[start..<found.lowerBound]) { events.append(event) }
            start = found.upperBound
            searched = start
        }
        buffer = Data(buffer[start...]) // its places begin from zero again
        searched = max(0, buffer.count - 1)
        return events
    }

    private static func event(_ text: Data) -> LiveEvent? {
        if text.first == UInt8(ascii: ":") { return LiveEvent(name: "") }
        guard let line = text.firstIndex(of: 10), text.starts(with: Data("event: ".utf8)), text[text.index(after: line)...].starts(with: Data("data: ".utf8)),
              let data = (try? JSONSerialization.jsonObject(with: Data(text[(line + 7)...]))) as? JSONObject else { return nil }
        return LiveEvent(name: String(decoding: text[(text.startIndex + 7)..<line], as: UTF8.self), data: data)
    }
}
