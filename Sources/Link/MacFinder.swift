import Foundation

/// Looks for the Mac when its address may have changed. Every address is asked only to prove that it is that Mac.
struct MacFinder {
    enum Outcome: Equatable { case found(IPv4), notFound(isDenied: Bool, isTooLarge: Bool) }

    /// The two values to adjust on a real iPhone: for the Wi-Fi it is on, and for networks beyond a VPN.
    static let nearTimeout: TimeInterval = 1.5, farTimeout: TimeInterval = 3
    static let atOnce = 64
    /// The last address is waited for longer, but the search does not wait for it.
    private static let lastTimeout: TimeInterval = 5, headStart = Duration.milliseconds(1500)

    var identity: Data
    var port: UInt16
    var last: IPv4?
    /// From the most recent.
    var remembered: [LocalNetwork]
    /// Where this device is.
    var here: [LocalNetwork]
    /// Nil if the Mac is there.
    var probe: @Sendable (MacHost, TimeInterval) async -> LinkFailure? = { await MacConnection.probe($0, within: $1) }

    /// Each address once: first the network of this device, then the others.
    var plan: [(address: IPv4, timeout: TimeInterval)] {
        var seen = Set(here.map(\.address)) // this device itself
        if let last { seen.insert(last) }
        let near = here.map { network in
            // Around the address the Mac had there, which matters only in a network too large to be tried whole.
            (remembered.first { $0.isSame(as: network) } ?? network, Self.nearTimeout)
        }
        let far = remembered.filter { r in !here.contains { $0.isSame(as: r) } }.map { ($0, Self.farTimeout) }
        return (near + far).flatMap { network, timeout in network.candidates.filter { seen.insert($0).inserted }.map { ($0, timeout) } }
    }

    private enum Event { case probed(IPv4, LinkFailure?), searchNow }

    func find() async -> Outcome {
        let probe = probe
        func host(_ address: IPv4) -> MacHost { MacHost(address: address, port: port, identity: identity) }
        return await withTaskGroup(of: Event.self) { group in
            var left = plan[...], isSearching = false, isDenied = false
            func more() {
                guard let (address, timeout) = left.popFirst() else { return }
                let host = host(address)
                group.addTask { .probed(address, await probe(host, timeout)) }
            }
            func search() {
                guard !isSearching else { return }
                isSearching = true
                for _ in 0..<Self.atOnce { more() }
            }
            if let last {
                let host = host(last)
                group.addTask { .probed(last, await probe(host, Self.lastTimeout)) }
                group.addTask { try? await Task.sleep(for: Self.headStart); return .searchNow }
            } else { search() }
            for await event in group {
                if Task.isCancelled { break }
                switch event {
                case .searchNow: search()
                case .probed(let address, nil):
                    group.cancelAll()
                    return .found(address)
                case .probed(_, let failure):
                    if failure == .denied { isDenied = true }
                    if isSearching { more() } else { search() }
                }
            }
            group.cancelAll()
            return .notFound(isDenied: isDenied, isTooLarge: (here + remembered).contains(where: \.isTooLarge))
        }
    }
}
