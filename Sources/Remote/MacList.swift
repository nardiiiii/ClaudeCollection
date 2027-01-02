import Foundation
import Network
import Observation

/// A row of the list with every Mac: specs/011-native-ios/data-model.md, "Riga dell'elenco".
struct MacRow: Identifiable {
    enum Kind {
        case mac(isOpen: Bool)
        /// The Mac is open but has nothing to show yet, or has a problem.
        case status
        case favorite(RemoteOverview.Project)
        /// `project` is nil for a folder that only holds others.
        case folder(name: String, project: RemoteOverview.Project?, isOpen: Bool, hasContent: Bool)
        case chat(RemoteOverview.OpenChat, isLast: Bool)
        /// Of the subscription used on that Mac.
        case limits(RemoteLimits)
    }
    /// The same path may be on two Macs: the Mac is part of it.
    let id: String
    let session: MacSession
    let kind: Kind
    /// The Macs are at level 0.
    let depth: Int
}

/// All the linked Macs. Each one goes on by itself; only the search is shared, and it tells none of them about the others.
@MainActor
@Observable
final class MacList {
    private(set) var sessions: [MacSession] = []
    /// The rows that are open, by id: a choice of the phone.
    var expanded: Set<String> = [] { didSet { if expanded != oldValue { onExpand(expanded) } } }

    @ObservationIgnored var onSave: (KnownMac) -> Void = { _ in }
    @ObservationIgnored var onRemove: (KnownMac) -> Void = { _ in }
    @ObservationIgnored var onExpand: (Set<String>) -> Void = { _ in }
    /// New lists have come from a Mac.
    @ObservationIgnored var onOverview: (MacSession) -> Void = { _ in }
    /// The networks this device is on.
    @ObservationIgnored var here: () -> [LocalNetwork] = { LocalNetwork.ofThisDevice() }

    private var missing: [String: MacSession] = [:]
    private var isGathering = false
    private var searches: [Task<Void, Never>] = []
    private var isActive = false
    private var isOnline = true
    private var place: [LocalNetwork] = []
    @ObservationIgnored private var monitor: NWPathMonitor?

    init(_ macs: [KnownMac] = []) { sessions = macs.sorted(by: KnownMac.precedes).map(makeSession) }

    /// The Macs saved on the phone, read after the list was made.
    func restore(_ macs: [KnownMac]) {
        sessions.forEach { $0.deactivate() }
        sessions = macs.sorted(by: KnownMac.precedes).map(makeSession)
        if isActive { sessions.forEach { $0.activate() } }
    }

    private func makeSession(_ mac: KnownMac) -> MacSession {
        let session = MacSession(mac)
        session.onLost = { [weak self] in self?.lost($0) }
        session.onRemember = { [weak self] in self?.onSave($0) }
        session.onOverview = { [weak self] in self?.onOverview($0) }
        return session
    }

    func session(_ id: String) -> MacSession? { sessions.first { $0.id == id } }

    // MARK: Life

    func activate() {
        guard !isActive else { return }
        isActive = true
        if monitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in MainActor.assumeIsolated { self?.networkChanged(isOnline: path.status == .satisfied) } }
            monitor.start(queue: .main)
            self.monitor = monitor
        }
        place = here()
        sessions.forEach { $0.activate() }
    }

    func deactivate() {
        isActive = false
        sessions.forEach { $0.deactivate() }
        searches.forEach { $0.cancel() }
        (searches, missing) = ([], [:])
    }

    private func networkChanged(isOnline: Bool) {
        let place = here(), isNew = isOnline != self.isOnline || place != self.place
        (self.isOnline, self.place) = (isOnline, place)
        guard isNew, isActive else { return }
        for session in sessions {
            switch session.state {
            case .revoked, .incompatible: break
            default: session.retry()
            }
        }
    }

    // MARK: Search

    private func lost(_ session: MacSession) {
        guard isOnline else { return session.notFound(.offline) }
        missing[session.id] = session
        guard !isGathering else { return }
        isGathering = true
        // At launch they are all missing: a moment later they are looked for together.
        Task {
            await Task.yield()
            isGathering = false
            search()
        }
    }

    private func search() {
        let wanted = Array(missing.values), here = here()
        missing = [:]
        guard isActive, !wanted.isEmpty else { return }
        let targets = wanted.map { MacFinder(identity: $0.mac.identity, port: $0.mac.port, last: $0.mac.address, remembered: $0.mac.networks, here: here) }
        let task = Task {
            await MacSearch(targets: targets).run { identity, outcome in
                guard !Task.isCancelled, let session = wanted.first(where: { $0.mac.identity == identity }) else { return }
                switch outcome {
                case .found(let address): session.found(at: address)
                case .notFound(let isDenied, let isTooLarge): session.notFound(isDenied ? .denied : .noMac(isTooLarge: isTooLarge))
                }
            }
        }
        searches.append(task)
        if searches.count > 8 { searches.removeFirst() }
    }

    // MARK: Changes

    /// A Mac already known only gets its new key: it keeps its place and its name.
    func add(_ mac: KnownMac) {
        if let known = session(mac.id) {
            var new = known.mac
            (new.key, new.port, new.address) = (mac.key, mac.port, mac.address)
            new.networks = mac.networks.reversed().reduce(new.networks) { LocalNetwork.remembering($1, in: $0) }
            if !mac.name.isEmpty { new.name = mac.name }
            known.update(new)
        } else {
            var new = mac
            new.order = (sessions.map(\.mac.order).max() ?? -1) + 1
            let session = makeSession(new)
            sessions.append(session)
            onSave(new)
            expanded.insert(session.id)
            if isActive { session.activate() }
        }
    }

    func remove(_ session: MacSession) {
        session.deactivate()
        sessions.removeAll { $0 === session }
        missing[session.id] = nil
        expanded = expanded.filter { $0 != session.id && !$0.hasPrefix(session.id + "|") }
        onRemove(session.mac)
    }

    /// An empty name gives back the one of the Mac.
    func rename(_ session: MacSession, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var mac = session.mac
        mac.ownName = name.isEmpty ? nil : name
        session.update(mac)
    }

    /// `target` is the place among the others, once it has been taken out.
    func move(_ session: MacSession, to target: Int) {
        guard let from = sessions.firstIndex(where: { $0 === session }) else { return }
        sessions.remove(at: from)
        sessions.insert(session, at: min(max(target, 0), sessions.count))
        for (i, s) in sessions.enumerated() where s.mac.order != i {
            var mac = s.mac
            mac.order = i
            s.update(mac)
        }
    }

    /// Only the Mac in front sends the news of a view; the others, those of their lists.
    func show(_ view: RemoteView?, on session: MacSession?) {
        for other in sessions where other !== session { other.show(nil) }
        session?.show(view)
    }

    // MARK: Rows

    func toggle(_ row: MacRow) { expanded.formSymmetricDifference([row.id]) }

    var rows: [MacRow] {
        sessions.flatMap { session -> [MacRow] in
            let isOpen = expanded.contains(session.id)
            let head = MacRow(id: session.id, session: session, kind: .mac(isOpen: isOpen), depth: 0)
            return isOpen ? [head] + content(of: session) : [head]
        }
    }

    private func content(of session: MacSession) -> [MacRow] {
        guard let overview = session.overview else { return [MacRow(id: session.id + "|status", session: session, kind: .status, depth: 1)] }
        func id(_ key: String) -> String { session.id + "|" + key }
        let all = overview.rows
        let hasContent = Dictionary(zip(all, all.dropFirst()).map { ($0.key, $1.depth > $0.depth) }) { $1 }
        let shown = RemoteOverview.visible(all) { expanded.contains(id($0.key)) }
        let folders = overview.favorites.compactMap { overview.projects[$0] }.map { MacRow(id: id("favorite|" + $0.id), session: session, kind: .favorite($0), depth: 1) }
            + shown.map { row in
                MacRow(id: id(row.key), session: session, kind: .folder(name: row.name, project: row.project.flatMap { overview.projects[$0] },
                                                                       isOpen: expanded.contains(id(row.key)), hasContent: hasContent[row.key] ?? false), depth: row.depth + 1)
            }
        // While the Mac is being looked for again its lists stay, with what is wrong above them.
        let notice = session.isLinked || session.state == .reconnecting || session.state == .opening ? []
            : [MacRow(id: id("status"), session: session, kind: .status, depth: 1)]
        let limits = overview.limits.map { [MacRow(id: id("limits"), session: session, kind: .limits($0), depth: 1)] } ?? []
        return notice + limits + withChats(folders, overview)
    }

    private func withChats(_ folders: [MacRow], _ overview: RemoteOverview) -> [MacRow] {
        SidebarRow.rows(folders, path: { $0.project?.id }, chats: overview.openChats, chatPath: \.project).map { row in
            switch row {
            case .folder(let folder): folder
            case .chat(let chat, let folder, let isLast):
                MacRow(id: folder.session.id + "|chat|" + chat.id, session: folder.session, kind: .chat(chat, isLast: isLast), depth: folder.depth + 1)
            }
        }
    }

    /// The projects of every Mac that match, and the Macs that could not be searched.
    func results(_ text: String) -> (rows: [MacRow], excluded: [MacSession]) {
        let rows = sessions.flatMap { session -> [MacRow] in
            guard let overview = session.overview else { return [] }
            let found = overview.projects.values.filter { $0.matches(text) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard !found.isEmpty else { return [] }
            return [MacRow(id: session.id, session: session, kind: .mac(isOpen: true), depth: 0)] + found.map { p in
                MacRow(id: session.id + "|found|" + p.id, session: session, kind: p.isFavorite ? .favorite(p) : .folder(name: p.name, project: p, isOpen: false, hasContent: false), depth: 1)
            }
        }
        return (rows, sessions.filter { $0.overview == nil })
    }
}

extension MacRow {
    var project: RemoteOverview.Project? {
        switch kind {
        case .favorite(let p): p
        case .folder(_, let p, _, _): p
        default: nil
        }
    }
}
