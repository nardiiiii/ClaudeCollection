import Foundation

/// Looks for several Macs in one round: each address is asked once, and only to prove which of them it is.
/// A Mac is given up as soon as its own addresses are over, without waiting for the others.
struct MacSearch {
    typealias Outcome = MacFinder.Outcome

    /// `identity`, `port`, `last` and `remembered` of each Mac.
    var targets: [MacFinder]
    var probe: @Sendable (IPv4, UInt16, Set<Data>, TimeInterval) async -> Result<Data, LinkFailure> = {
        await MacConnection.probe($0, port: $1, identities: $2, within: $3)
    }

    private static let lastTimeout: TimeInterval = 5, headStart = Duration.milliseconds(1500)

    private struct Place: Hashable { let address: IPv4, port: UInt16 }
    private enum Event { case probed(Place, Result<Data, LinkFailure>), searchNow }

    private struct Target {
        let finder: MacFinder
        var left: ArraySlice<(address: IPv4, timeout: TimeInterval)>
        /// Its last address did not answer, or is taking long: the others are tried too.
        var isSearching: Bool
        var isOver = false
        /// Addresses asked and not answered yet.
        var waiting: Set<Place> = []
    }

    /// `report` is called once for each Mac, as soon as its outcome is known.
    @MainActor
    func run(_ report: @escaping @MainActor (Data, Outcome) -> Void) async {
        let probe = probe
        var all = targets.map { Target(finder: $0, left: $0.plan[...], isSearching: $0.last == nil) }
        var asked: Set<Place> = [], answered: Set<Place> = [], isDenied = false, running = 0, turn = 0

        func missing(on port: UInt16) -> Set<Data> { Set(all.filter { !$0.isOver && $0.finder.port == port }.map(\.finder.identity)) }

        /// The next address to ask, taking one Mac at a time so that none waits for the whole list of another.
        func next() -> (Place, TimeInterval)? {
            for _ in all.indices {
                let i = turn % all.count
                turn += 1
                guard !all[i].isOver, all[i].isSearching else { continue }
                while let (address, timeout) = all[i].left.popFirst() {
                    let place = Place(address: address, port: all[i].finder.port)
                    if answered.contains(place) { continue }
                    all[i].waiting.insert(place)
                    if asked.insert(place).inserted { return (place, timeout) }
                }
            }
            return nil
        }

        func settle() {
            for i in all.indices where !all[i].isOver && all[i].isSearching && all[i].left.isEmpty && all[i].waiting.isEmpty {
                all[i].isOver = true
                let f = all[i].finder
                report(f.identity, .notFound(isDenied: isDenied, isTooLarge: (f.here + f.remembered).contains(where: \.isTooLarge)))
            }
        }

        await withTaskGroup(of: Event.self) { @MainActor group in
            @MainActor func ask(_ place: Place, _ timeout: TimeInterval) {
                let identities = missing(on: place.port)
                running += 1
                group.addTask { .probed(place, await probe(place.address, place.port, identities, timeout)) }
            }
            @MainActor func fill() {
                while running < MacFinder.atOnce, let (place, timeout) = next() { ask(place, timeout) }
                settle()
            }
            for i in all.indices {
                guard let last = all[i].finder.last else { continue }
                let place = Place(address: last, port: all[i].finder.port)
                all[i].waiting.insert(place)
                if asked.insert(place).inserted { ask(place, Self.lastTimeout) }
            }
            group.addTask { try? await Task.sleep(for: Self.headStart); return .searchNow }
            fill()
            while !all.allSatisfy(\.isOver), let event = await group.next() {
                if Task.isCancelled { break }
                switch event {
                case .searchNow: for i in all.indices { all[i].isSearching = true }
                case .probed(let place, let result):
                    running -= 1
                    answered.insert(place)
                    if case .success(let identity) = result, let i = all.firstIndex(where: { $0.finder.identity == identity && !$0.isOver }) {
                        all[i].isOver = true
                        report(identity, .found(place.address))
                    }
                    if case .failure(.denied) = result { isDenied = true }
                    for i in all.indices where all[i].waiting.remove(place) != nil { all[i].isSearching = true }
                }
                fill()
            }
            group.cancelAll()
        }
    }
}
