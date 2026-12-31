import Foundation

/// What a phone follows. It says that something changed and is asked what, once there is room to send it.
@MainActor
class PhoneFeed {
    fileprivate(set) weak var stream: PhoneStream?
    fileprivate var isDirty = false

    /// False if changes cannot be noticed: the page then says it is not live.
    func start() -> Bool { true }
    func stop() {}
    /// Sends the difference from what the phone already has.
    func send() {}

    final func changed() {
        isDirty = true
        stream?.schedule()
    }

    final func emit(_ name: String, _ data: JSONObject) { stream?.emit(name, data) }
}

/// The news for one page, as server-sent events. One piece at a time is on its way: what changes meanwhile is sent as it
/// is when the piece has left, so a slow network skips the steps in between instead of falling behind.
@MainActor
final class PhoneStream {
    let device: String
    let opened = ContinuousClock.now
    private let write: (Data, @escaping @MainActor () -> Void) -> Void
    private let onClose: () -> Void
    private var feeds: [PhoneFeed] = []
    private var waiting = Data()
    private var isSending = false
    private(set) var isClosed = false
    private var lastProgress = ContinuousClock.now
    private var pump: Task<Void, Never>?
    private var heart: Task<Void, Never>?

    /// Also leaves time to a published property, which announces a change just before making it.
    private static let interval = Duration.milliseconds(33)
    private static let beat = Duration.seconds(5), patience = Duration.seconds(15)
    private static let pieceLength = 64 * 1024

    init(device: String, write: @escaping (Data, @escaping @MainActor () -> Void) -> Void, onClose: @escaping () -> Void) {
        self.device = device
        self.write = write
        self.onClose = onClose
    }

    func start(_ feeds: [PhoneFeed], hello: JSONObject) {
        self.feeds = feeds
        feeds.forEach { $0.stream = self }
        let isWatched = feeds.map { $0.start() }.allSatisfy { $0 }
        emit("hello", hello.merging(["isWatched": isWatched]) { $1 })
        feeds.forEach { $0.isDirty = true }
        pumpNow()
        heart = Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.beat)
                guard !Task.isCancelled, let self else { return }
                if isSending {
                    if ContinuousClock.now - lastProgress > Self.patience { close() }
                } else { push(Data(":\n\n".utf8)) }
            }
        }
    }

    func emit(_ name: String, _ data: JSONObject) {
        guard !isClosed, JSONSerialization.isValidJSONObject(data),
              let body = try? JSONSerialization.data(withJSONObject: data, options: .withoutEscapingSlashes) else { return }
        push(Data("event: \(name)\ndata: ".utf8) + body + Data("\n\n".utf8))
    }

    /// The last word, before closing.
    func end(_ reason: String) {
        guard !isClosed else { return }
        emit("bye", ["reason": reason])
        stopFeeds()
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            close()
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        stopFeeds()
        onClose()
    }

    private func stopFeeds() {
        heart?.cancel()
        pump?.cancel()
        feeds.forEach { $0.stop() }
        feeds = []
    }

    fileprivate func schedule() {
        guard pump == nil, !isSending, !isClosed else { return }
        pump = Task { [weak self] in
            try? await Task.sleep(for: Self.interval)
            guard !Task.isCancelled, let self else { return }
            pump = nil
            pumpNow()
        }
    }

    private func pumpNow() {
        guard !isSending, !isClosed else { return }
        // Several events of one change leave together.
        isGathering = true
        for feed in feeds where feed.isDirty {
            feed.isDirty = false
            feed.send()
        }
        isGathering = false
        flush()
    }
    private var isGathering = false

    private func push(_ data: Data) {
        waiting += data
        if !isGathering { flush() }
    }

    private func flush() {
        guard !isSending, !waiting.isEmpty, !isClosed else { return }
        // In parts, so that a long one on a slow network still shows progress.
        let piece = Data(waiting.prefix(Self.pieceLength))
        waiting = Data(waiting.dropFirst(piece.count))
        isSending = true
        lastProgress = .now
        write(piece) { [weak self] in
            guard let self else { return }
            isSending = false
            lastProgress = .now
            flush()
            if !isSending, feeds.contains(where: \.isDirty) { schedule() }
        }
    }
}

/// Follows a folder until `stop`.
@MainActor
final class PhoneWatch {
    private let watcher: FolderWatcher
    private var task: Task<Void, Never>?

    /// Nil if the system cannot watch it, for example on a network disk.
    init?(_ folder: String, matters: @escaping @Sendable (String, Bool) -> Bool, onChange: @escaping @MainActor (FolderChange) -> Void) {
        let watcher = FolderWatcher(folder, matters: matters)
        guard watcher.start() else { return nil }
        self.watcher = watcher
        task = Task { for await _ in watcher.signals { onChange(watcher.take()) } }
    }

    func stop() {
        task?.cancel()
        task = nil
        watcher.stop()
    }
}
