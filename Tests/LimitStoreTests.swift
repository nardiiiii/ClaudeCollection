import Foundation
import Testing
@testable import ClaudeCollection

@MainActor
@Suite struct LimitStoreTests {
    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }
    private final class Reader {
        var answers: [LimitAnswer] = []
        var calls = 0
        func next() -> LimitAnswer {
            calls += 1
            return answers.isEmpty ? LimitAnswer(result: .unavailable, account: "A") : answers.removeFirst()
        }
    }
    private final class Flag { var on = true }
    private struct Saved: Decodable {
        var account: String?
        var readings: [LimitReading]
    }

    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var reset: Date { start.addingTimeInterval(4 * 86400) }

    private func store(_ file: URL, _ clock: Clock, reader: Reader? = nil, flag: Flag? = nil) -> LimitStore {
        LimitStore(fileURL: file, defaults: temporaryDefaults(),
                   read: { reader?.next() ?? LimitAnswer(result: .unavailable, account: nil) },
                   isInForeground: { flag?.on ?? true },
                   now: { clock.now })
    }

    private func week(_ used: Double, resets: Date) -> LimitSnapshot {
        LimitSnapshot(values: [.week: LimitValue(used: used, resetsAt: resets)])
    }

    private func advance(_ clock: Clock, _ seconds: TimeInterval) {
        clock.now = clock.now.addingTimeInterval(seconds)
    }

    /// Waits for a background save or read to finish. The time only matters when it fails.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !condition() {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    private func savedReadings(_ file: URL) -> [LimitReading]? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }?.readings
    }

    @Test func dropIsKeptBackUntilASecondReadingConfirmsIt() {
        let clock = Clock(start)
        let s = store(temporaryFolder().appendingPathComponent("limits.json"), clock)
        s.receive(week(50, resets: reset), account: "A")
        advance(clock, 60)
        s.receive(week(46, resets: reset), account: "A")
        #expect(s.current(.week)?.used == 50)
        advance(clock, 60)
        s.receive(week(46, resets: reset), account: "A")
        #expect(s.current(.week)?.used == 50)
        advance(clock, 600)
        s.receive(week(46, resets: reset), account: "A")
        #expect(s.current(.week)?.used == 46)
    }

    @Test func readingsOfOtherAccountsDoNotReplaceMine() {
        let clock = Clock(start)
        let s = store(temporaryFolder().appendingPathComponent("limits.json"), clock)
        s.receive(week(40, resets: reset), account: "A")
        s.receive(week(70, resets: reset), account: "B")
        #expect(s.current(.week)?.used == 70)
        s.receive(LimitSnapshot(values: [:]), account: "A")
        #expect(s.current(.week)?.used == 40)
    }

    @Test func aWindowThatHasResetShowsNoOldPercentage() {
        let clock = Clock(start)
        let s = store(temporaryFolder().appendingPathComponent("limits.json"), clock)
        s.receive(LimitSnapshot(values: [.fiveHour: LimitValue(used: 40, resetsAt: start.addingTimeInterval(3600))]), account: "A")
        advance(clock, 3601)
        #expect(s.current(.fiveHour) == nil)
        #expect(s.status(of: .fiveHour, now: clock.now) == .waiting)
    }

    @Test func corruptFileIsIgnoredAndReplacedBySaving() async {
        let file = temporaryFolder().appendingPathComponent("limits.json")
        try! Data("{non è json".utf8).write(to: file)
        let clock = Clock(start)
        let s = store(file, clock)
        #expect(s.status(of: .week, now: clock.now) == .waiting)
        s.receive(week(40, resets: reset), account: "A")
        #expect(await eventually { self.savedReadings(file)?.first?.used == 40 })
    }

    @Test func readingSurvivesARestart() async {
        let file = temporaryFolder().appendingPathComponent("limits.json")
        let clock = Clock(start)
        store(file, clock).receive(week(40, resets: reset), account: "A")
        #expect(await eventually { self.savedReadings(file)?.count == 1 })
        #expect(store(file, clock).current(.week)?.used == 40)
    }

    /// Without the service Claude Code repeats its last answer as if it were new.
    @Test func anOldAnswerDoesNotPassForANewReading() async {
        let clock = Clock(start)
        let reader = Reader()
        let old = LimitSnapshot(values: [.week: LimitValue(used: 30, resetsAt: reset),
                                         .fiveHour: LimitValue(used: 89, resetsAt: start.addingTimeInterval(-60))])
        let new = LimitSnapshot(values: [.week: LimitValue(used: 31, resetsAt: reset),
                                         .fiveHour: LimitValue(used: 11, resetsAt: start.addingTimeInterval(3600))])
        reader.answers = [LimitAnswer(result: .limits(old), account: "A"), LimitAnswer(result: .limits(new), account: "A")]
        let s = store(temporaryFolder().appendingPathComponent("limits.json"), clock, reader: reader)
        s.becameActive()
        #expect(await eventually { !s.isUpdating })
        #expect(s.current(.week) == nil)
        advance(clock, 300)
        s.becameActive()
        #expect(await eventually { !s.isUpdating })
        #expect(s.current(.week)?.used == 31)
        #expect(s.current(.fiveHour)?.used == 11)
    }

    @Test func refusalsDelayTheNextAutomaticAttemptLonger() async {
        let clock = Clock(start)
        let reader = Reader()
        let s = store(temporaryFolder().appendingPathComponent("limits.json"), clock, reader: reader)
        s.becameActive()
        #expect(await eventually { !s.isUpdating })
        advance(clock, 299)
        s.becameActive()
        #expect(reader.calls == 1)
        advance(clock, 1)
        s.becameActive()
        #expect(await eventually { !s.isUpdating })
        #expect(reader.calls == 2)
        advance(clock, 599)
        s.becameActive()
        #expect(reader.calls == 2)
        advance(clock, 1)
        s.becameActive()
        #expect(await eventually { !s.isUpdating })
        #expect(reader.calls == 3)
    }

    @Test func nothingIsReadInTheBackground() async throws {
        let clock = Clock(start)
        let reader = Reader()
        let flag = Flag()
        flag.on = false
        let s = store(temporaryFolder().appendingPathComponent("limits.json"), clock, reader: reader, flag: flag)
        s.becameActive()
        try await Task.sleep(for: .milliseconds(30))
        #expect(reader.calls == 0)
    }

    @Test func accountWithoutSubscriptionShowsNoLimits() async {
        let clock = Clock(start)
        let reader = Reader()
        reader.answers = [LimitAnswer(result: .noSubscription, account: "A")]
        let s = store(temporaryFolder().appendingPathComponent("limits.json"), clock, reader: reader)
        s.updateNow()
        #expect(await eventually { !s.isUpdating })
        #expect(s.status(of: .week, now: clock.now) == .unavailable)
        #expect(s.forecast(.week, now: clock.now) == nil)
    }

    @Test func manualUpdateTooSoonReturnsWhenItIsAllowed() async {
        let clock = Clock(start)
        let reader = Reader()
        reader.answers = [LimitAnswer(result: .limits(week(40, resets: reset)), account: "A")]
        let s = store(temporaryFolder().appendingPathComponent("limits.json"), clock, reader: reader)
        #expect(s.updateNow() == nil)
        #expect(await eventually { !s.isUpdating })
        advance(clock, 60)
        #expect(s.updateNow() == clock.now.addingTimeInterval(240))
        #expect(reader.calls == 1)
        advance(clock, 240)
        #expect(s.updateNow() == nil)
        #expect(await eventually { reader.calls == 2 })
    }
}
