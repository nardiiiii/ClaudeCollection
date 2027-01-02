import SwiftUI
import WebKit

/// What is open in the app, and the Macs it knows.
@MainActor
@Observable
final class AppModel {
    let list: MacList
    @ObservationIgnored let local = LocalState()
    /// The Keychain did not answer: the Macs may be there, so nothing is overwritten.
    private(set) var isUnreadable = false
    let lock = AppLock()
    let notices = Notices()
    let desk = ProjectDesk()
    let shared = SharedFile()
    /// Notifications, for all the Macs and for one.
    var wantsNotices = UserDefaults.standard.object(forKey: "notificationsEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(wantsNotices, forKey: "notificationsEnabled")
            if wantsNotices { notices.ask() }
        }
    }
    private var mutedMacs: Set<String> = []

    /// Beside the list, or over it on a narrow screen.
    private(set) var detail: Place?
    /// What was opened from there.
    var path: [Place] = [] { didSet { if path != oldValue { follow() } } }
    /// Only to go there: after a step back from a chat the system calls it the list, while the chats of the project are on screen.
    var column = NavigationSplitViewColumn.sidebar
    /// On a wide screen the user can hide the list.
    var columns = NavigationSplitViewVisibility.automatic
    /// Asked with the keyboard: the list takes it back once its search has the cursor.
    var wantsSearch = false
    /// On a narrow screen, as the list itself says when it comes and goes.
    var isListShown = true { didSet { if isListShown != oldValue { follow() } } }
    /// False while the list and what is open stand side by side.
    var isCompact = true { didSet { if isCompact != oldValue { follow() } } }

    /// What is being written, by Mac and chat: a message on its way outlives its view.
    @ObservationIgnored private var writers: [String: ChatWriter] = [:]
    var isShowingSettings = false
    /// Something asked to a Mac that did not go well.
    var actionProblem: String?

    private(set) var isPairing = false
    private(set) var pairingProblem: String?

    init() {
        list = MacList()
        mutedMacs = local.mutedMacs
        desk.model = self
        shared.model = self
        SharedFile.forgetAll()
        list.onOverview = { [weak self] in self?.newLists(of: $0) }
        notices.onOpen = { [weak self] place in
            guard let self, list.session(place.mac) != nil else { return }
            isShowingSettings = false
            open(place)
        }
        load()
        // Version 1 was made of pages, which kept filters and tabs here.
        if !UserDefaults.standard.bool(forKey: "hasForgottenPages") {
            UserDefaults.standard.set(true, forKey: "hasForgottenPages")
            WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        }
    }

    private func load() {
        do {
            let macs = try Keychain.load()
            isUnreadable = false
            list.restore(macs)
        } catch { isUnreadable = true; return }
        list.expanded = local.expanded
        list.onSave = { try? Keychain.save($0) } // if it fails, the next time the Mac is searched for again
        list.onRemove = { [weak self] mac in
            Keychain.remove(mac)
            self?.local.forget(mac: mac.id)
        }
        list.onExpand = { [weak self] in self?.local.expanded = $0 }
        // The Mac that version 1 knew is open, like any other just linked.
        if local.isNew { list.expanded = Set(list.sessions.map(\.id)) }
        if let last = local.view, list.session(last.mac) != nil { open(last) }
    }

    // MARK: Life

    func activate() {
        if isUnreadable { load() }
        notices.startAgain()
        list.activate()
        follow()
    }

    func deactivate() {
        local.saveNow()
        list.deactivate()
    }

    // MARK: Notifications

    /// Behind the lock the user sees nothing, whatever is open.
    private var seen: Place? { lock.needsUnlock ? nil : front }

    private func newLists(of session: MacSession) {
        let front = seen.flatMap { $0.mac == session.id ? $0.view : nil }
        askForNotices()
        notices.read(session, front: front, isOn: wantsNotices && !isMuted(session))
    }

    /// With the lists on screen the user knows what the notifications are for.
    func askForNotices() {
        if wantsNotices, !lock.needsUnlock, list.sessions.contains(where: { $0.overview != nil }) { notices.ask() }
    }

    func isMuted(_ session: MacSession) -> Bool { mutedMacs.contains(session.id) }
    func setMuted(_ muted: Bool, _ session: MacSession) {
        if muted { mutedMacs.insert(session.id) } else { mutedMacs.remove(session.id) }
        local.mutedMacs = mutedMacs
    }

    // MARK: Navigation

    /// What is opened from a side of the project, such as a chat, keeps it behind, as when it is opened from there.
    func open(_ place: Place) {
        detail = Place(mac: place.mac, view: place.view.side)
        path = place.view.isSide ? [] : [place]
        column = .detail
        isListShown = false
        follow()
    }

    /// Another side of the project on screen: its chats, its files or its history.
    func turn(to side: RemoteView) {
        guard let detail, side.isSide, side.project == detail.view.project else { return }
        self.detail = Place(mac: detail.mac, view: side)
        if case .git = side { history = self.detail }
        follow()
    }

    /// The folder of a project has another name, and so another id, or is in the Trash.
    func projectLeft(_ old: String, for new: String?, on session: MacSession) {
        guard let detail, detail.mac == session.id, detail.view.project == old else { return }
        if let new, front != nil { open(Place(mac: session.id, view: .project(new))) } else {
            (self.detail, path) = (new.map { Place(mac: session.id, view: .project($0)) }, [])
            column = .sidebar
            follow()
        }
    }

    enum Side { case chats, files, git }
    /// The last history on screen, with the branches chosen there.
    @ObservationIgnored private var history: Place?

    /// With the keyboard, from wherever the user is in the project.
    func leap(to side: Side) {
        guard let detail else { return }
        let project = detail.view.project
        path = []
        switch side {
        case .chats: turn(to: .project(project))
        case .files: turn(to: .files(project: project))
        case .git:
            let known = history.flatMap { $0.mac == detail.mac && $0.view.project == project ? $0.view : nil }
            turn(to: known ?? .git(project: project, scope: GitScope()))
        }
        column = .detail
    }

    func search() {
        columns = .all
        column = .sidebar
        wantsSearch = true
    }

    /// The view in front.
    var front: Place? { isCompact && isListShown ? nil : opened }
    /// What the Mac is asked for. It never depends on what the system says is on screen, or a view could wait forever for news nobody asked.
    private var opened: Place? { path.last ?? detail }

    private func follow() {
        local.view = front
        if let seen, case .chat(_, let id) = seen.view { notices.forget(mac: seen.mac, chat: id) }
        list.show(opened?.view, on: opened.flatMap { list.session($0.mac) })
    }

    // MARK: Writing

    /// For a chat, or for a new one of the project.
    func writer(_ session: MacSession, _ view: RemoteView) -> ChatWriter {
        var chat: String?
        if case .chat(_, let id) = view { chat = id }
        let draft = chat ?? "new|" + view.project, key = session.id + "|" + draft
        if let known = writers[key], known.session === session { return known }
        let writer = ChatWriter(session: session, project: view.project, chat: chat, text: local.draft(mac: session.id, chat: draft),
                                attachments: local.attachments(mac: session.id, chat: draft), folder: LocalState.folder(mac: session.id))
        writer.onText = { [weak self, mac = session.id] in self?.local.setDraft($0, mac: mac, chat: draft) }
        writer.onAttachments = { [weak self, mac = session.id] in self?.local.setAttachments($0, mac: mac, chat: draft) }
        writer.onOpened = { [weak self, weak session, weak writer] id, text, purpose in
            guard let self, let session else { return }
            let new = RemoteView.chat(project: view.project, id: id), next = self.writer(session, new)
            next.text = text
            if let writer { next.takeOver(writer) }
            if let i = path.lastIndex(of: Place(mac: session.id, view: view)) { path[i] = Place(mac: session.id, view: new) }
            switch purpose {
            case .send: Task { await next.send() }
            case .options: next.wantsOptions = true
            case .commands: break // the list goes on by itself
            }
        }
        writers[key] = writer
        return writer
    }

    /// For what has no place of its own to say that it went wrong.
    func act(_ name: String, _ params: JSONObject, on session: MacSession) {
        Task {
            guard let problem = await session.act(name, params).problem else { return }
            actionProblem = list.sessions.count > 1 ? "\(session.name): \(problem)" : problem
        }
    }

    func unlink(_ session: MacSession) {
        writers = writers.filter { $0.value.session !== session }
        if detail?.mac == session.id {
            (detail, path) = (nil, [])
            column = .sidebar
        }
        list.remove(session)
        mutedMacs.remove(session.id)
        notices.forget(mac: session.id)
        if list.sessions.isEmpty {
            lock.reset()
            isShowingSettings = false
        }
    }

    // MARK: Linking

    func forgetPairingProblem() { pairingProblem = nil }

    /// Reads a code of a Mac, new or known: the others are not touched. True if it is linked.
    func pair(_ text: String) async -> Bool {
        guard !isPairing else { return false }
        isPairing = true
        defer { isPairing = false }
        pairingProblem = await link(text)
        return pairingProblem == nil
    }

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
            guard let about = try? JSONDecoder().decode(MacSession.About.self, from: body), let key = about.key else {
                return "Il Mac ha dato una risposta inattesa. Riprova con un nuovo codice."
            }
            guard about.protocol >= LinkProtocol.minimum, about.isEnough else { return "ClaudeCollection sul Mac è troppo vecchia per questa app: aggiornala." }
            let mac = KnownMac(identity: code.identity, key: key, port: code.port, address: code.address,
                               networks: [LocalNetwork(address: code.address, prefix: code.prefix)], name: about.name ?? "")
            // Saved before it is used, or it would be lost when the app closes. The list then keeps name and place of a known one.
            if list.session(mac.id) == nil {
                do { try Keychain.save(mac) } catch { return "L'iPhone non ha potuto salvare il collegamento nel Portachiavi. Riprova." }
            }
            list.add(mac)
            return nil
        } catch {
            switch error as? LinkFailure {
            case .stranger: return "Ha risposto un altro dispositivo, non il Mac del codice. Mostra un nuovo codice sul Mac e riprova."
            case .denied: return "Serve l'accesso alla rete locale: attivalo in Impostazioni › ClaudeCollection › Rete locale."
            default: return "Il Mac non risponde. Controlla che l'iPhone sia sulla stessa rete, o con WireGuard acceso, e inquadra di nuovo il codice."
            }
        }
    }
}

extension EnvironmentValues {
    /// The Mac and the project of the conversation on screen: where its pictures and long texts are asked for.
    @Entry var macSession: MacSession?
    @Entry var projectID = ""
    /// The chat on screen, nil inside an agent: what its agents and commands do is opened from there.
    @Entry var chatPlace: RemoteView?
}
