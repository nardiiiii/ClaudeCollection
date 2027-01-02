#if !ENGINE
import Combine
#endif
import Foundation

enum LimitWindow: String, Codable, CaseIterable, Sendable { case fiveHour, week }

/// What Claude reports about one window. `used` goes from 0 to 100.
struct LimitValue: Equatable, Sendable {
    var used: Double
    var resetsAt: Date
}

struct LimitSnapshot: Equatable, Sendable {
    var values: [LimitWindow: LimitValue]
}

/// Answer to a request for the limits, with the account it is about (a fingerprint, never the email).
struct LimitAnswer: Sendable {
    enum Result: Equatable, Sendable {
        case limits(LimitSnapshot)
        /// The account has no subscription limits.
        case noSubscription
        /// Claude could not be asked, or the service refused.
        case unavailable
    }
    var result: Result
    var account: String?
}

/// Limits of the account in use: readings kept on disk, polled in the foreground, and what the panel shows.
@MainActor
final class LimitStore: ObservableObject {
    enum Status: Equatable { case waiting, fresh, stale, unavailable }

    @Published private(set) var isUpdating = false
    @Published var hours: ActiveHours {
        didSet { defaults.set(try? JSONEncoder().encode(hours), forKey: Self.hoursKey) }
    }

    private static let hoursKey = "limitsActiveHours"
    private static let retention: TimeInterval = 8 * 86400
    private static let staleAfter: TimeInterval = 6 * 3600
    private static let interval: TimeInterval = 300
    private static let backoff: [TimeInterval] = [300, 600, 1200, 2400, 3600]
    private static let tickInterval: TimeInterval = 30
    /// A drop of this many points is kept back until a second reading confirms it.
    private static let dropThreshold = 3.0
    private static let confirmAfter: TimeInterval = 600
    private static let writeInterval: TimeInterval = 600
    /// Two readings of one window whose reset times differ by less than this are the same window.
    private static let sameWindowTolerance: TimeInterval = 300

    private struct Disk: Codable {
        var account: String?
        var readings: [LimitReading]
    }

    private let fileURL: URL
    private let defaults: UserDefaults
    private let read: () async -> LimitAnswer
    private let isInForeground: () -> Bool
    private let now: () -> Date
    private let queue = DispatchQueue(label: "claudeprojects.limits", qos: .utility)

    private var readings: [LimitReading]
    private var account: String?
    /// Account known to have no subscription limits.
    private var noSubscriptionAccount: String?
    private var pending: [LimitWindow: LimitReading] = [:]
    /// When the last point of each window was written, to write at most one every 10 minutes.
    private var lastWritten: [LimitWindow: Date] = [:]
    private var lastAttempt: Date?
    private var failures = 0
    private var automaticNotBefore = Date.distantPast
    private var timer: Timer?

    init(fileURL: URL, defaults: UserDefaults = .standard, read: @escaping () async -> LimitAnswer, isInForeground: @escaping () -> Bool, now: @escaping () -> Date = { .now }) {
        self.fileURL = fileURL
        self.defaults = defaults
        self.read = read
        self.isInForeground = isInForeground
        self.now = now
        let disk = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(Disk.self, from: $0) }
        readings = disk?.readings ?? []
        account = disk?.account
        hours = defaults.data(forKey: Self.hoursKey).flatMap { try? JSONDecoder().decode(ActiveHours.self, from: $0) } ?? .standard
    }

    static var defaultFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appendingPathComponent(Paths.dataFolderName, isDirectory: true)
            .appendingPathComponent("limits.json")
    }

    func status(of window: LimitWindow, now date: Date = .now) -> Status {
        if let account, account == noSubscriptionAccount { return .unavailable }
        guard let latest = reading(window, at: date) else { return .waiting }
        return date.timeIntervalSince(latest.readAt) > Self.staleAfter ? .stale : .fresh
    }

    func current(_ window: LimitWindow) -> LimitReading? {
        reading(window, at: now())
    }

    func history(_ window: LimitWindow) -> [LimitReading] {
        windowReadings(window)
    }

    func forecast(_ window: LimitWindow, now date: Date = .now) -> Forecast? {
        guard status(of: window, now: date) != .unavailable, let latest = reading(window, at: date) else { return nil }
        return Forecast.make(current: latest, readings: windowReadings(window), hours: hours, now: date)
    }

    /// The window that runs out first; ties go to the higher projected use, then to five hours.
    var critical: LimitWindow? {
        let date = now()
        let candidates = LimitWindow.allCases.compactMap { window in
            forecast(window, now: date).map { (window: window, forecast: $0) }
        }
        return candidates.min { a, b in
            let runA = a.forecast.runsOutAt ?? .distantFuture
            let runB = b.forecast.runsOutAt ?? .distantFuture
            if runA != runB { return runA < runB }
            if a.forecast.projected != b.forecast.projected { return a.forecast.projected > b.forecast.projected }
            return a.window == .fiveHour
        }?.window
    }

    /// A reading from a chat: it starts no request, but delays the next automatic one.
    func receive(_ snapshot: LimitSnapshot, account incoming: String?) {
        automaticNotBefore = max(automaticNotBefore, now().addingTimeInterval(Self.interval))
        apply(snapshot, account: incoming)
    }

    func start() {
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        }
        becameActive()
    }

    func becameActive() {
        let date = now()
        guard !isUpdating, isInForeground(), date >= automaticNotBefore, date >= earliestAttempt else { return }
        perform(at: date)
    }

    /// Manual update. Returns nil if a reading was started, or the date from which it will be possible.
    @discardableResult
    func updateNow() -> Date? {
        let date = now()
        guard !isUpdating, isInForeground(), date >= earliestAttempt else {
            return max(earliestAttempt, date)
        }
        perform(at: date)
        return nil
    }

    private var earliestAttempt: Date {
        guard let lastAttempt else { return .distantPast }
        let wait = failures == 0 ? Self.interval : Self.backoff[min(failures, Self.backoff.count) - 1]
        return lastAttempt.addingTimeInterval(wait)
    }

    private func tick() {
        objectWillChange.send()
        becameActive()
    }

    private func perform(at date: Date) {
        lastAttempt = date
        automaticNotBefore = date.addingTimeInterval(Self.interval)
        isUpdating = true
        Task {
            let answer = await read()
            finish(answer)
        }
    }

    private func finish(_ answer: LimitAnswer) {
        isUpdating = false
        switch answer.result {
        // When the service does not answer, Claude Code gives its last saved answer without saying so.
        // A window already over gives it away: the other values are just as old, and must not pass for new.
        case .limits(let snapshot) where snapshot.values.values.contains { $0.resetsAt <= now() }:
            failures += 1
        case .limits(let snapshot):
            failures = 0
            apply(snapshot, account: answer.account)
        case .noSubscription:
            failures = 0
            let id = answer.account ?? account ?? "" // an API key has no account
            if id != account { switchAccount(to: id) }
            noSubscriptionAccount = id
            save()
        case .unavailable:
            failures += 1
        }
    }

    private func apply(_ snapshot: LimitSnapshot, account incoming: String?) {
        guard let id = incoming ?? account else { return }
        if id != account { switchAccount(to: id) }
        let date = now()
        for (window, value) in snapshot.values where (0...100).contains(value.used) && value.resetsAt > date {
            accept(LimitReading(account: id, window: window, used: value.used, resetsAt: value.resetsAt, readAt: date))
        }
        if noSubscriptionAccount == id { noSubscriptionAccount = nil }
        save()
    }

    private func switchAccount(to id: String) {
        account = id
        pending = [:]
        lastWritten = [:]
    }

    /// Keeps the higher value of a window; a drop of at least three points counts once a second reading confirms it.
    private func accept(_ reading: LimitReading) {
        let window = reading.window
        guard let index = readings.lastIndex(where: { $0.account == reading.account && $0.window == window }),
              abs(readings[index].resetsAt.timeIntervalSince(reading.resetsAt)) < Self.sameWindowTolerance else {
            readings.append(reading)
            pending[window] = nil
            lastWritten[window] = reading.readAt
            return
        }

        let kept = readings[index].used
        var value = kept
        if reading.used >= kept {
            value = reading.used
            pending[window] = nil
        } else if kept - reading.used < Self.dropThreshold {
            pending[window] = nil
        } else if let first = pending[window], reading.readAt.timeIntervalSince(first.readAt) >= Self.confirmAfter {
            value = reading.used
            pending[window] = nil
        } else {
            pending[window] = pending[window] ?? reading
            readings[index].readAt = reading.readAt
            return
        }

        let written = value != kept || reading.readAt.timeIntervalSince(lastWritten[window] ?? .distantPast) >= Self.writeInterval
        guard written else {
            readings[index].readAt = reading.readAt
            return
        }
        readings.append(LimitReading(account: reading.account, window: window, used: value, resetsAt: reading.resetsAt, readAt: reading.readAt))
        lastWritten[window] = reading.readAt
    }

    private func reading(_ window: LimitWindow, at date: Date) -> LimitReading? {
        guard let latest = windowReadings(window).last, latest.resetsAt > date else { return nil }
        return latest
    }

    /// Readings of the account's latest window, oldest first.
    private func windowReadings(_ window: LimitWindow) -> [LimitReading] {
        let mine = readings.filter { $0.account == account && $0.window == window }
        guard let latest = mine.last else { return [] }
        return mine.filter { abs($0.resetsAt.timeIntervalSince(latest.resetsAt)) < Self.sameWindowTolerance }
    }

    private func save() {
        let date = now()
        readings.removeAll { date.timeIntervalSince($0.readAt) > Self.retention }
        guard let data = try? JSONEncoder().encode(Disk(account: account, readings: readings)) else { return }
        let url = fileURL
        queue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? data.writeWhole(to: url)) != nil else { return }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
