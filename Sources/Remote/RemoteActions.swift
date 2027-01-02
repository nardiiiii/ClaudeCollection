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
    let session: MacSession
    let project: String
    /// Nil until the new chat is open on the Mac.
    let chat: String?
    var text: String { didSet { if text != oldValue { problem = nil; onText(text) } } }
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
    private var doubtIsAboutOpening = false

    /// To keep the draft.
    @ObservationIgnored var onText: (String) -> Void = { _ in }
    /// The new chat is open, and what was being written goes on from there: to be sent, or still a draft.
    @ObservationIgnored var onOpened: (_ chat: String, _ text: String, _ sends: Bool) -> Void = { _, _, _ in }

    init(session: MacSession, project: String, chat: String?, text: String) {
        (self.session, self.project, self.chat, self.text) = (session, project, chat, text)
    }

    var canSend: Bool { !isSending && !trimmed.isEmpty }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func dropDoubt() { doubt = nil }

    /// The user has read `doubt` and goes on.
    func confirm() async { if doubtIsAboutOpening { await showOptions(confirmed: true) } else { await send(confirmed: true) } }

    /// Only an open chat has a mode, a model and a context: the others are opened first, without writing anything in them.
    func showOptions(isOpen: Bool = false, confirmed: Bool = false, patience: ActionPatience = ActionPatience()) async {
        guard !isOpen else { wantsOptions = true; return }
        guard !isSending else { return }
        (isSending, isOpening) = (true, true)
        (problem, doubt) = (nil, nil)
        defer { (isSending, isOpening) = (false, false) }
        var params: JSONObject = ["project": project]
        if let chat { params["chat"] = chat }
        if confirmed { params["confirmed"] = true }
        switch await session.act("chat.open", params, patience: patience) {
        case .done(let result):
            if chat != nil { wantsOptions = true } else if let id = result.text("chat") {
                let draft = text
                text = ""
                onOpened(id, draft, false)
            } else { problem = "La chat è stata aperta sul Mac: la trovi nell'elenco." }
        case .refused("inUse", let message): (doubt, doubtIsAboutOpening) = (message, true)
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
        if confirmed { params["confirmed"] = true }
        switch await session.act(chat == nil ? "chat.open" : "chat.send", params, patience: patience) {
        case .done(let result):
            if chat == nil {
                // Without its name the chat is open, but it is not known which one it is.
                guard let id = result.text("chat") else { problem = "La chat è stata aperta sul Mac: la trovi nell'elenco, con il messaggio ancora da scrivere."; return }
                text = ""
                onOpened(id, message, true)
            } else {
                text = ""
                sent += 1
            }
        case .refused("inUse", let message): (doubt, doubtIsAboutOpening) = (message, false)
        case .refused(_, let message): problem = message
        case .notArrived: problem = "Il messaggio non è arrivato: controlla il collegamento e invialo di nuovo."
        case .toCheck:
            problem = chat == nil ? "Non so se la chat è stata aperta: controlla l'elenco prima di riprovare."
                : "Non so se il messaggio è arrivato: controlla la chat prima di inviarlo di nuovo."
        }
    }
}
