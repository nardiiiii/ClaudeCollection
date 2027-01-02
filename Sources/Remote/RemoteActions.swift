import Foundation
import Observation

/// What became of something asked to a Mac.
enum ActionOutcome {
    case done(JSONObject)
    /// By the Mac, or by the app when the Mac cannot be asked. The message is for the user.
    case refused(code: String, message: String)
    /// Nothing happened on the Mac, nor will it later.
    case notArrived
    /// Nobody can say: the user looks before trying again.
    case toCheck

    /// What to tell the user; nil if all went well.
    var problem: String? {
        switch self {
        case .done: nil
        case .refused(_, let message): message
        case .notArrived: "La richiesta non è arrivata al Mac: controlla il collegamento e riprova."
        case .toCheck: "Non so se l'azione è riuscita: controlla prima di riprovare."
        }
    }
}

/// Something asked to a Mac whose outcome is not known yet.
struct RemoteAction: Identifiable, Equatable {
    let id: String
    let name: String
    /// The chat, and the request of Claude it answers.
    let chat: String?, request: String?
}

/// How long to insist on knowing an outcome. The tests shorten it.
struct ActionPatience {
    /// For the answer to the action itself, then the outcome is asked for.
    var answer: TimeInterval = 15
    /// In all, while the Mac does not answer: the app may be looking for it on another network.
    var silence: TimeInterval = 90
    /// In all, while the Mac says it is still at it.
    var running: TimeInterval = 60
    var pause: TimeInterval = 1.5
}

extension MacSession {
    func isActing(_ name: String, chat: String) -> Bool { acting.contains { $0.name == name && $0.chat == chat } }
    func isAnswering(_ request: String) -> Bool { acting.contains { $0.request == request } }

    /// Asks this Mac to do something, at most once: if the answer is lost the outcome is asked for, the action is never sent again.
    /// It goes on until the outcome is known, also if the view that asked is gone.
    func act(_ name: String, _ params: JSONObject, patience: ActionPatience = ActionPatience()) async -> ActionOutcome {
        guard state == .linked else { return .refused(code: "notLinked", message: "\(self.name) non è collegato: riprova quando torna disponibile.") }
        guard canWrite else { return Self.readOnly }
        let id = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        guard let body = try? JSONSerialization.data(withJSONObject: ["id": id, "name": name, "params": params]) else { return .notArrived }
        guard body.count <= 400 * 1024 else { return .refused(code: "tooLong", message: "Il testo è troppo lungo: dividilo in più messaggi.") }
        began(RemoteAction(id: id, name: name, chat: params.text("chat"), request: params.text("request")))
        defer { ended(id) }
        return await Task { await self.carry(id, body, patience) }.value // not cancelled with the view
    }

    private static let readOnly = ActionOutcome.refused(code: "readOnly", message: "Questo iPhone può solo leggere. Il permesso di scrivere si dà dal Mac.")
    private static let revoked = ActionOutcome.refused(code: "unlinked", message: "Il collegamento è stato tolto dal Mac.")

    private func carry(_ id: String, _ body: Data, _ patience: ActionPatience) async -> ActionOutcome {
        let request = MacRequest(method: "POST", target: "/api/action", key: mac.key, headers: ["Content-Type": "application/json"], body: body)
        do {
            let (status, answer) = try await MacConnection.ask(host, request, within: 5, silence: patience.answer)
            switch status {
            case 200: if let outcome = Self.outcome(answer) { return outcome }
            case 401: return Self.revoked
            case 403: return Self.readOnly
            case 413: return .refused(code: "tooLong", message: "Il testo è troppo lungo: dividilo in più messaggi.")
            case 400..<500: return .refused(code: "invalidRequest", message: "Il Mac non ha capito la richiesta. Aggiorna l'app e ClaudeCollection sul Mac.")
            default: break
            }
        } catch {
            // Until the Mac has proved who it is nothing leaves: only after that the action may have arrived.
            if let failure = error as? LinkFailure, failure != .broken { return .notArrived }
        }
        return await settle(id, patience)
    }

    /// Nil while the Mac is still at it, or if the answer makes no sense.
    private static func outcome(_ data: Data) -> ActionOutcome? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject else { return nil }
        return switch o.text("state") {
        case "done": .done(o.object("result") ?? [:])
        case "refused": .refused(code: o.text("code") ?? "failed", message: o.text("message") ?? "Il Mac ha rifiutato l'azione.")
        case "unknown": .notArrived // and now it is cancelled there
        case "interrupted": .toCheck
        default: nil
        }
    }

    private func settle(_ id: String, _ patience: ActionPatience) async -> ActionOutcome {
        var silence = 0.0, running = 0.0
        while silence < patience.silence, running < patience.running {
            let start = ContinuousClock.now
            // Where the Mac is now, with the key it has now: it may have moved meanwhile.
            let request = MacRequest(target: Self.target("/api/action", [("id", id)]), key: mac.key)
            let answer = try? await MacConnection.ask(host, request, within: 5)
            if let answer {
                switch answer.status {
                case 200: if let outcome = Self.outcome(answer.body) { return outcome }
                case 400..<500: return .toCheck // no longer linked, or linked again as another phone
                default: break
                }
            }
            try? await Task.sleep(for: .seconds(patience.pause))
            // The time the app spent suspended says nothing about the Mac.
            let spent = min((ContinuousClock.now - start) / .seconds(1), 15)
            if answer?.status == 200 { running += spent } else { silence += spent }
        }
        return .toCheck
    }
}

/// What the user is writing in a chat, or to start a new one. It outlives the view, so that a message on its way is never lost nor sent twice.
@MainActor
@Observable
final class ChatWriter {
    /// Why a chat was opened on the Mac, and so what comes next.
    enum Next: Equatable { case send, options, commands }

    let session: MacSession
    let project: String
    /// Nil until the new chat is open on the Mac.
    let chat: String?
    var text: String { didSet { if text != oldValue { problem = nil; onText(text) } } }
    /// They leave with the message, once all are on the Mac.
    private(set) var attachments: [Attachment] { didSet { if attachments != oldValue { onAttachments(attachments) } } }
    private var states: [String: Attachment.State] = [:]
    /// Where the copies of the attached files are kept.
    let folder: URL
    private var uploading: Task<Void, Never>?
    private(set) var isSending = false
    /// The chat is being opened only to show its settings.
    private(set) var isOpening = false
    /// How many messages have left.
    private(set) var sent = 0
    /// Why the last message did not leave. The text is still there.
    private(set) var problem: String?
    /// The chat was in use elsewhere a moment ago: the Mac wants the user to confirm, with these words.
    private(set) var doubt: String?

    /// The settings were asked for: they show as soon as the chat is open on the Mac.
    var wantsOptions = false
    private var doubtful = Next.send

    /// What "/" offers in this chat; nil until the Mac has said it. The list comes from Claude Code, chat by chat.
    private(set) var commands: [SlashCommand]?

    /// To keep the draft.
    @ObservationIgnored var onText: (String) -> Void = { _ in }
    @ObservationIgnored var onAttachments: ([Attachment]) -> Void = { _ in }
    /// The new chat is open, and what was being written goes on from there: to be sent, or still a draft.
    @ObservationIgnored var onOpened: (_ chat: String, _ text: String, _ next: Next) -> Void = { _, _, _ in }

    init(session: MacSession, project: String, chat: String?, text: String, attachments: [Attachment] = [], folder: URL = .temporaryDirectory) {
        (self.session, self.project, self.chat, self.text, self.attachments, self.folder) = (session, project, chat, text, attachments, folder)
        upload()
    }

    var canSend: Bool { !isSending && (!trimmed.isEmpty || !attachments.isEmpty) && attachments.allSatisfy { state(of: $0) == .ready } }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Attachments

    /// False if the app on the Mac is too old to take them.
    var canAttach: Bool { session.features.contains("attachments") }

    func state(of a: Attachment) -> Attachment.State { a.path != nil ? .ready : states[a.id] ?? .waiting }
    func location(of a: Attachment) -> URL? { a.file.map { folder.appendingPathComponent($0) } }

    func attach(_ new: [Attachment]) {
        let fresh = new.filter { n in !attachments.contains { $0.id == n.id } }, room = max(0, Attachment.most - attachments.count)
        attachments += fresh.prefix(room)
        if fresh.count > room {
            delete(Array(fresh.dropFirst(room)))
            problem = "Un messaggio può avere al massimo \(Attachment.most) allegati."
        }
        upload()
    }

    func detach(_ id: String) {
        guard !isSending else { return }
        delete(attachments.filter { $0.id == id })
        attachments.removeAll { $0.id == id }
        states[id] = nil
        problem = nil
    }

    func retry(_ id: String) {
        guard case .failed = states[id] else { return }
        states[id] = nil
        upload()
    }

    func refuseAttachment(_ problem: String) { self.problem = problem }

    /// The chat was new and now is open: what was attached goes on from here.
    func takeOver(_ other: ChatWriter) {
        let (new, known) = (other.attachments, other.states)
        (other.attachments, other.states) = ([], [:])
        states.merge(known) { $1 }
        attachments += new
        upload()
    }

    private func delete(_ gone: [Attachment]) {
        for file in gone.compactMap(location) { try? FileManager.default.removeItem(at: file) }
    }

    /// One at a time, until none is waiting.
    private func upload() {
        guard uploading == nil, attachments.contains(where: { state(of: $0) == .waiting }) else { return }
        uploading = Task { [weak self, session] in
            while let (next, file) = self?.nextUpload {
                await Uploads.send(next, from: file, to: session) { [weak self] state in
                    guard let self, attachments.contains(where: { $0.id == next.id }) else { return false }
                    if states[next.id] != state { states[next.id] = state }
                    return true
                }
            }
            self?.uploading = nil
        }
    }

    private var nextUpload: (Attachment, URL)? {
        attachments.first { state(of: $0) == .waiting }.flatMap { a in location(of: a).map { (a, $0) } }
    }

    // MARK: Commands

    var canListCommands: Bool { session.features.contains("commands") }

    /// Of an open chat. `isReady` when Claude Code has said them to the Mac: until then it is only started, and the news will say when.
    func loadCommands(isReady: Bool) async {
        guard let chat, canListCommands else { return }
        guard isReady else {
            if !session.isActing("chat.open", chat: chat) { _ = await session.act("chat.open", ["project": project, "chat": chat]) }
            return
        }
        guard let data = try? await session.ask("/api/commands", [("project", project), ("chat", chat)]),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject, !o.flag("loading") else { return }
        commands = o.list("commands").map {
            SlashCommand(name: $0.text("name") ?? "", description: $0.text("description") ?? "", argumentHint: $0.text("argumentHint") ?? "",
                         aliases: $0.texts("aliases"), origin: $0.text("origin") ?? "", isTerminalOnly: $0.flag("isTerminalOnly"))
        }
    }

    /// The commands that fit what is being written; nil when it is not a command. It ends with the first word.
    var commandQuery: String? { isSending && !isOpening ? nil : SlashSearch.query(in: text, cursor: text.utf16.count) }

    func choose(_ command: SlashCommand) { text = "/\(command.name) " }

    // MARK: Sending

    func dropDoubt() { doubt = nil }

    /// The user has read `doubt` and goes on.
    func confirm() async { if doubtful == .send { await send(confirmed: true) } else { await open(for: doubtful, confirmed: true) } }

    /// Only an open chat has a mode, a model and a context: the others are opened first, without writing anything in them.
    func showOptions(isOpen: Bool = false, confirmed: Bool = false, patience: ActionPatience = ActionPatience()) async {
        if isOpen { wantsOptions = true } else { await open(for: .options, confirmed: confirmed, patience: patience) }
    }

    /// Without writing anything in it.
    func open(for next: Next, confirmed: Bool = false, patience: ActionPatience = ActionPatience()) async {
        guard !isSending else { return }
        (isSending, isOpening) = (true, true)
        (problem, doubt) = (nil, nil)
        defer { (isSending, isOpening) = (false, false) }
        var params: JSONObject = ["project": project]
        if let chat { params["chat"] = chat }
        if confirmed { params["confirmed"] = true }
        switch await session.act("chat.open", params, patience: patience) {
        case .done(let result):
            if chat != nil { wantsOptions = next == .options } else if let id = result.text("chat") {
                let draft = text
                text = ""
                onOpened(id, draft, next)
            } else { problem = "La chat è stata aperta sul Mac: la trovi nell'elenco." }
        case .refused("inUse", let message): (doubt, doubtful) = (message, next)
        case let outcome: problem = outcome.problem
        }
    }

    /// `confirmed` only after the user has answered to `doubt`.
    func send(confirmed: Bool = false, patience: ActionPatience = ActionPatience()) async {
        guard canSend else { return }
        isSending = true
        (problem, doubt) = (nil, nil)
        defer { isSending = false }
        let message = trimmed
        var params: JSONObject = ["project": project]
        if let chat { params["chat"] = chat; params["text"] = message }
        let attached = attachments
        if chat != nil, !attached.isEmpty {
            params["attachments"] = attached.filter { $0.path == nil }.map(\.id)
            params["files"] = attached.compactMap(\.path)
        }
        if confirmed { params["confirmed"] = true }
        switch await session.act(chat == nil ? "chat.open" : "chat.send", params, patience: patience) {
        case .done(let result):
            if chat == nil {
                // Without its name the chat is open, but it is not known which one it is.
                guard let id = result.text("chat") else { problem = "La chat è stata aperta sul Mac: la trovi nell'elenco, con il messaggio ancora da scrivere."; return }
                text = ""
                onOpened(id, message, .send)
            } else {
                text = ""
                delete(attached)
                attachments = []
                states = [:]
                sent += 1
            }
        case .refused("inUse", let message): (doubt, doubtful) = (message, .send)
        case .refused("attachmentMissing", _):
            // The Mac keeps them for a day, and a draft may be older.
            states = [:]
            problem = "Sul Mac mancava un allegato: lo sto inviando di nuovo. Quando è pronto, invia il messaggio."
            upload()
        case .refused(_, let message): problem = message
        case .notArrived: problem = "Il messaggio non è arrivato: controlla il collegamento e invialo di nuovo."
        case .toCheck:
            problem = chat == nil ? "Non so se la chat è stata aperta: controlla l'elenco prima di riprovare."
                : "Non so se il messaggio è arrivato: controlla la chat prima di inviarlo di nuovo."
        }
    }
}
