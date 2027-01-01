import Foundation
import Network
import UIKit

enum NotFoundReason: Equatable { case offline, denied, noMac(isTooLarge: Bool) }
enum SearchStatus: Equatable { case searching(showsHelp: Bool), cancelled, notFound(NotFoundReason) }

/// The link with the Mac: remembers it, finds it again when its address changes, and says what to show.
/// Every contact goes through `MacConnection`, which sends nothing to who is not that Mac.
@MainActor
final class MacLink: ObservableObject {
    enum State: Equatable {
        /// No Mac yet, or the user wants another one.
        case unlinked
        /// The Keychain did not answer: the Mac may be there, so nothing is overwritten.
        case unreadable
        /// The first moments: most times the Mac answers at once, and a search screen would only flash.
        case opening
        case searching(SearchStatus)
        case linked(IPv4)
        /// Said by the Mac itself, after it proved who it is.
        case revoked
        case incompatible(isAppOld: Bool)
    }

    @Published private(set) var state = State.unlinked
    @Published private(set) var mac: KnownMac?
    @Published private(set) var macVersion = ""
    /// Grows each time the Mac is found after it was lost: the pages must ask for everything again.
    @Published private(set) var timesFound = 0
    /// The pages stay open under the search, so that the view comes back where it was.
    @Published private(set) var showsPages = false
    /// While a code is being used, and what went wrong with the last one.
    @Published private(set) var isPairing = false
    @Published private(set) var pairingProblem: String?

    private var search: Task<Void, Never>?
    private let monitor = NWPathMonitor()
    private var isOnline = true
    /// Which networks the phone is on: a change is a reason to look again.
    private var place: [LocalNetwork] = []
    private var isActive = false
    private var isLost = false

    /// What `/api/mac` and `/api/pair` say.
    private struct About: Decodable {
        struct Network: Decodable { let address: String, prefix: Int }
        let `protocol`: Int, minimum: Int
        var version: String?, networks: [Network]?, key: String?
        var known: [LocalNetwork] { (networks ?? []).compactMap { n in IPv4(n.address).map { LocalNetwork(address: $0, prefix: n.prefix) } } }
    }

    init() {
        load()
        monitor.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated { self?.networkChanged(isOnline: path.status == .satisfied) }
        }
        monitor.start(queue: .main)
    }

    private func load() {
        do { mac = try Keychain.load() } catch { state = .unreadable; return }
        state = mac == nil ? .unlinked : .opening
    }

    // MARK: Life of the app

    /// The app is in front again: the Mac may have moved meanwhile.
    func activate() {
        isActive = true
        if state == .unreadable { load() }
        switch state {
        case .linked, .opening, .searching: look()
        default: break
        }
    }

    /// No search goes on in the background.
    func deactivate() {
        isActive = false
        search?.cancel()
        search = nil
    }

    private func networkChanged(isOnline: Bool) {
        let place = LocalNetwork.ofThisDevice(), isNew = isOnline != self.isOnline || place != self.place
        (self.isOnline, self.place) = (isOnline, place)
        guard isNew, isActive else { return }
        switch state {
        case .linked, .opening, .searching(.searching), .searching(.notFound): look()
        default: break
        }
    }

    // MARK: Search

    func retry() { look() }

    func cancelSearch() {
        search?.cancel()
        search = nil
        state = .searching(.cancelled)
    }

    /// The page could not reach the Mac. One search at a time: many requests may fail together.
    func lost() {
        guard isActive, search == nil, case .linked = state else { return }
        look()
    }

    private func look() {
        guard let mac else { return }
        isLost = true
        search?.cancel()
        guard isOnline else { search = nil; state = .searching(.notFound(.offline)); return }
        search = Task { [weak self] in
            await self?.find(mac)
            if !Task.isCancelled { self?.search = nil }
        }
    }

    private func find(_ mac: KnownMac) async {
        // Most times the Mac is where it was: nothing is shown unless that takes longer than a moment.
        let patience = Task { [weak self] in
            try await Task.sleep(for: .milliseconds(1500))
            self?.state = .searching(.searching(showsHelp: false))
            try await Task.sleep(for: .milliseconds(18500))
            self?.state = .searching(.searching(showsHelp: true))
        }
        defer { patience.cancel() }
        let finder = MacFinder(identity: mac.identity, port: mac.port, last: mac.address, remembered: mac.networks, here: LocalNetwork.ofThisDevice())
        let outcome = await finder.find()
        guard !Task.isCancelled else { return }
        switch outcome {
        case .found(let address):
            let failure = await greet(mac, at: address)
            guard !Task.isCancelled else { return }
            if failure != nil { state = .searching(.notFound(.noMac(isTooLarge: false))) }
        case .notFound(let isDenied, let isTooLarge): state = .searching(.notFound(isDenied ? .denied : .noMac(isTooLarge: isTooLarge)))
        }
    }

    /// Shows the key to the Mac found there, learns its networks and goes on. The failure of the link, if any; what the Mac answered is in `state`.
    private func greet(_ mac: KnownMac, at address: IPv4) async -> LinkFailure? {
        let host = MacHost(address: address, port: mac.port, identity: mac.identity)
        do {
            let (status, body) = try await MacConnection.ask(host, MacRequest(target: "/api/mac", key: mac.key), within: 5)
            guard !Task.isCancelled, self.mac?.key == mac.key else { return nil }
            switch status {
            case 200:
                guard let about = try? JSONDecoder().decode(About.self, from: body) else { return .broken }
                guard about.protocol >= LinkProtocol.minimum else { state = .incompatible(isAppOld: false); return nil }
                macVersion = about.version ?? ""
                remember(address, about.known)
                show(address)
            case 401: state = .revoked; showsPages = false
            case 426: state = .incompatible(isAppOld: true)
            default: return .broken
            }
            return nil
        } catch { return error as? LinkFailure ?? .broken }
    }

    private func show(_ address: IPv4) {
        state = .linked(address)
        showsPages = true
        if isLost { isLost = false; timesFound += 1 }
    }

    /// For what the pages ask: nil while the Mac is being looked for.
    var host: MacHost? {
        guard let mac, case .linked(let address) = state else { return nil }
        return MacHost(address: address, port: mac.port, identity: mac.identity)
    }

    private func remember(_ address: IPv4, _ networks: [LocalNetwork]) {
        guard var mac else { return }
        mac.address = address
        if let network = networks.first(where: { $0.contains(address) }) {
            mac.networks = LocalNetwork.remembering(LocalNetwork(address: address, prefix: network.prefix), in: mac.networks)
        } else if let network = networks.first { mac.networks = LocalNetwork.remembering(network, in: mac.networks) }
        guard mac != self.mac else { return }
        self.mac = mac
        try? Keychain.save(mac) // if it fails, the next time it is searched for again
    }

    /// The page was told that this phone is no longer linked. Only the Mac, asked directly, is believed.
    func checkLink() {
        guard let mac, case .linked(let address) = state else { return }
        Task { _ = await greet(mac, at: address) }
    }

    /// An address written by hand, checked like all others. Nil if the Mac is there.
    func connect(to text: String) async -> String? {
        guard let mac, let address = IPv4(text) else { return "L'indirizzo non è valido." }
        search?.cancel()
        search = nil
        switch await greet(mac, at: address) {
        case nil: return nil
        case .stranger: return "A questo indirizzo risponde un altro dispositivo, non il tuo Mac. Non gli è stato inviato nulla."
        case .denied: return "Serve l'accesso alla rete locale: attivalo nelle Impostazioni dell'iPhone."
        case .silent: return "Nessuna risposta. Controlla l'indirizzo e che ClaudeCollection sia aperta sul Mac."
        case .broken: return "Il collegamento si è interrotto. Riprova."
        }
    }

    // MARK: Linking

    /// Reads a code; the caller asks for confirmation before replacing a Mac.
    func pair(_ text: String) async {
        guard !isPairing else { return }
        isPairing = true
        defer { isPairing = false }
        pairingProblem = await link(text)
    }

    func forgetProblem() { pairingProblem = nil }

    /// What went wrong, in words for the user.
    private func link(_ text: String) async -> String? {
        let code: LinkCode
        do { code = try LinkCode.read(text) } catch LinkCode.Problem.tooNew {
            return "Questo codice è di una versione più recente: aggiorna l'app sull'iPhone."
        } catch {
            return "Non è il codice per l'app. Sul Mac premi il pulsante QR in alto a destra e inquadra quello che compare."
        }
        let host = MacHost(address: code.address, port: code.port, identity: code.identity)
        var request = MacRequest(method: "POST", target: "/api/pair", key: code.code, headers: ["Content-Type": "application/json"])
        request.body = (try? JSONEncoder().encode(["name": UIDevice.current.model])) ?? Data()
        do {
            let (status, body) = try await MacConnection.ask(host, request, within: 10)
            switch status {
            case 200: break
            case 401: return "Codice scaduto o già usato. Sul Mac premi “Collega un iPhone” e inquadra quello nuovo."
            case 426: return "L'app è troppo vecchia per questo Mac: aggiornala sull'iPhone."
            default: return "Il Mac non ha accettato il collegamento. Riprova."
            }
            guard let about = try? JSONDecoder().decode(About.self, from: body), let key = about.key else { return "Il Mac ha dato una risposta inattesa. Riprova con un nuovo codice." }
            guard about.protocol >= LinkProtocol.minimum else { return "ClaudeCollection sul Mac è troppo vecchia per questa app: aggiornala." }
            let network = LocalNetwork(address: code.address, prefix: code.prefix)
            let linked = KnownMac(identity: code.identity, key: key, port: code.port, address: code.address, networks: [network])
            do { try Keychain.save(linked) } catch { return "L'iPhone non ha potuto salvare il collegamento nel Portachiavi. Riprova." }
            search?.cancel()
            search = nil
            mac = linked
            macVersion = about.version ?? ""
            show(code.address)
            return nil
        } catch {
            switch error as? LinkFailure {
            case .stranger: return "Ha risposto un altro dispositivo, non il Mac del codice. Mostra un nuovo codice sul Mac e riprova."
            case .denied: return "Serve l'accesso alla rete locale: attivalo in Impostazioni › ClaudeCollection › Rete locale."
            default: return "Il Mac non risponde. Controlla che l'iPhone sia sulla stessa rete, o con WireGuard acceso, e inquadra di nuovo il codice."
            }
        }
    }

    /// Nothing of the Mac stays on the phone. On the Mac the phone stays in the list until it is revoked there.
    func unlink() {
        search?.cancel()
        search = nil
        Keychain.remove()
        mac = nil
        macVersion = ""
        pairingProblem = nil
        showsPages = false
        state = .unlinked
    }
}
