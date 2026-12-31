import Foundation

/// What a remote interface may ask of a chat: the Windows app through the engine, and the phone. The rules are here once.
@MainActor
enum ChatRequests {
    /// What Claude Code needs to start in a folder, or why it cannot. Asks Claude nothing.
    static func installation(for path: String, chats: ChatManager, acceptsOutdated: Bool) async throws -> ClaudeInstallation {
        let installation = await chats.installation()
        switch chats.obstacle(path: path, installation: installation) {
        case nil: break
        case .folderMissing:
            throw EngineError(code: "folderMissing", message: "La cartella del progetto non è disponibile. Potrebbe essere stata spostata, rinominata o eliminata.")
        case .claudeMissing:
            throw EngineError(code: "claudeMissing", message: "Installa Claude Code da claude.com/claude-code e controlla che il comando “claude” funzioni nel terminale, poi riprova.")
        case .invalidOptions(let reason): throw EngineError(code: "invalidOptions", message: reason)
        case .untrusted:
            throw EngineError(code: "untrusted", message: "I file di un progetto possono eseguire codice sul tuo computer quando Claude si avvia. Continua solo se conosci chi li ha creati.")
        }
        guard let installation else { throw EngineError(code: "claudeMissing", message: "Claude Code non è installato.") }
        if installation.isOutdated, !acceptsOutdated {
            throw EngineError(code: "claudeOutdated", message: "È installata la versione \(installation.version ?? ""). Le chat nell'app sono state provate dalla \(ClaudeInstallation.minimumVersion) in poi e potrebbero non funzionare.\n\nPer aggiornare, esegui nel terminale: claude update")
        }
        return installation
    }

    /// Open or not: only an open chat may have no file yet.
    static func rename(_ id: String, project: String, to name: String, chats: ChatManager) throws -> String {
        guard let title = ChatTitle.clean(name) else { throw EngineError.invalid("title") }
        if let open = chats.chat(id: id) {
            try open.rename(title)
        } else if let file = TranscriptReader.url(session: id, project: project) {
            try ChatTitle.save(title, session: id, to: file)
        } else {
            throw EngineError(code: "unknownChat", message: "La chat non esiste più.")
        }
        return title
    }

    /// False if the request is not one of these.
    static func perform(_ method: String, _ p: Params, in c: LiveChat) async throws -> Bool {
        switch method {
        case "chat.send":
            guard c.canSend || c.canQueue else { throw EngineError(code: "busy", message: "La chat non può ricevere messaggi in questo momento.") }
            let text = try p.string("text")
            if let command = SlashSearch.exactMatch(c.commands ?? [], in: text), command.isTerminalOnly {
                throw EngineError(code: "terminalOnly", message: "Nel terminale incorporato prosegue questa stessa conversazione: lì potrai scrivere /\(command.name).")
            }
            c.sendOrQueue(MessageAttachments.compose(text: text, files: (p.values["files"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }))
        case "chat.unqueue": c.removeQueued(try p.string("message"))
        case "chat.sendQueued": c.sendQueued(try p.string("message"))
        case "chat.interrupt": c.interrupt()
        case "chat.answer": try answer(c, p)
        case "chat.setMode": c.setMode(PermissionMode(rawValue: try p.string("mode")))
        case "chat.setModel":
            let value = try p.string("model")
            guard let model = c.models.first(where: { $0.value == value }) else { throw EngineError.invalid("model") }
            c.setModel(model)
        case "chat.stopTask":
            guard await c.stopTask(try tool(p, in: c)) else { throw EngineError(code: "failed", message: "Claude Code non ha interrotto il comando.") }
        default: return false
        }
        return true
    }

    /// Only for a request still waiting: an old button must never approve something else.
    private static func answer(_ c: LiveChat, _ p: Params) throws {
        let id = try p.string("request")
        guard let request = c.pending.first(where: { $0.id == id }) else {
            throw EngineError(code: "staleRequest", message: "Questa richiesta non è più in attesa.")
        }
        let decision: RequestDecision
        switch try p.string("decision") {
        case "allow": decision = .allow
        case "allowSimilar":
            guard request.similar != nil else { throw EngineError.invalid("decision") }
            decision = .allowSimilar
        case "answer":
            guard let answers = p.values["answers"] as? [String: String] else { throw EngineError.invalid("answers") }
            decision = .answer(answers)
        case "deny":
            let why = switch request.kind {
            case .permission: "L'utente ha rifiutato questa azione."
            case .plan: "L'utente vuole continuare a pianificare. Chiedi che cosa cambiare nel piano."
            case .question: "L'utente preferisce non rispondere."
            }
            decision = .deny(why)
        default: throw EngineError.invalid("decision")
        }
        // The user must have seen the whole change before approving it.
        if request.isDiffPending, case .allow = decision { throw EngineError(code: "busy", message: "Preparo le differenze…") }
        if request.isDiffPending, case .allowSimilar = decision { throw EngineError(code: "busy", message: "Preparo le differenze…") }
        c.respond(to: request, decision)
    }

    static func tool(_ p: Params, in c: LiveChat) throws -> ToolCall {
        let id = try p.string("item")
        guard let item = c.items.last(where: { $0.id == id }), case .tool(let call) = item.content else { throw EngineError.invalid("item") }
        return call
    }
}
