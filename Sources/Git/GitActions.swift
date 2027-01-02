import Foundation

// What the menus of the Git view do. Nothing here starts without a click of the user: `begin` says what to ask, `perform`
// does it. See contracts/git-actions.md of specs/013-git-actions.

extension GitStore {
    // MARK: Menus

    func context(_ commit: String? = nil) -> GitMenuContext {
        GitMenuContext(status: status, remotes: remotes, links: links, selected: selectedCommit, filter: branchFilter,
                       reviewed: Set(reviews.keys), canDrop: commit.map(canDrop) ?? false)
    }

    func menu(ofStep id: String) -> [GitMenuItem] { menu(ofStep: id, context(id)) }

    func menu(ofStep id: String, _ context: GitMenuContext) -> [GitMenuItem] {
        if id == Self.uncommitted { return GitMenu.uncommitted(context) }
        guard let row = history.first(where: { $0.id == id }) else { return [] }
        return GitMenu.commit(row.commit, context)
    }
    var repositoryMenu: [GitMenuItem] { GitMenu.repository(context()) }
    var operationMenu: [GitMenuItem] { GitMenu.operation(context()) }

    /// A file of the list on screen.
    func menu(ofFile id: String) -> [GitMenuItem] {
        if selectedCommit == Self.uncommitted {
            guard let file = status?.changes.first(where: { $0.id == id }) else { return [] }
            return GitMenu.file(file, commit: nil, isComparison: false, review: nil, absolutePath: absolutePath(file.path))
        }
        guard let commit, let file = commit.files.first(where: { $0.id == id }) else { return [] }
        let isComparison = commit.comparedWith != nil
        return GitMenu.file(file, commit: commit.id.isEmpty ? nil : file.revision ?? commit.id, isComparison: isComparison,
                            review: isComparison ? nil : reviews[commit.id].map { $0.contains(file.path) }, absolutePath: absolutePath(file.path))
    }

    /// Taking a commit away moves those after it, which only works along a line without merges.
    private func canDrop(_ id: String) -> Bool {
        guard status?.head.branch != nil, status?.operation == nil, var next = status?.head.commit else { return false }
        for row in history where row.id == next {
            guard row.commit.parents.count == 1 else { return false }
            if row.id == id { return true }
            next = row.commit.parents[0]
        }
        return false
    }

    /// Where the repository is: the actions on the current branch start only from the place the user saw.
    private static func place(_ head: GitStatus.Head?) -> String {
        switch head {
        case .branch(let name, let commit): "\(name)\n\(commit)"
        case .detached(let commit): "\n\(commit)"
        case .unborn(let name): name
        case nil: ""
        }
    }

    // MARK: Asking

    /// What has to be asked before the action; what needs no question is done at once.
    func begin(_ action: GitAction) async throws -> GitStep {
        guard var form = try await form(for: action) else { return .done(try await perform(action, values: [:], head: nil)) }
        if Self.usesHead(action.kind) { form.head = Self.place(status?.head) }
        return .form(form)
    }

    static func usesHead(_ kind: GitAction.Kind) -> Bool {
        switch kind {
        case .cherryPick, .revert, .drop, .merge, .rebase, .reset, .pullInto, .applyStash, .popStash, .resetChanges, .stashChanges, .abortOperation, .skipOperation: true
        default: false
        }
    }

    private func reference(_ action: GitAction) throws -> GitReference {
        guard let found = references.first(where: { $0.id == action.reference }) else { throw GitError.refused("Il branch o il tag non esiste più.") }
        return found
    }
    private func subject(_ id: String?) -> String {
        guard let id else { return "" }
        let subject = history.first { $0.id == id }?.commit.subject ?? ""
        return "\(id.prefix(7))\(subject.isEmpty ? "" : " “\(subject.prefix(80))”")"
    }
    private func split(_ r: GitReference) throws -> (remote: String, branch: String) {
        guard let parts = GitMenuContext(remotes: remotes).remote(of: r.name) else { throw GitError.refused("Il remote di \(r.name) non è configurato.") }
        return parts
    }
    /// One toggle for each remote, or none if there is only one.
    private func remoteToggles(_ isOn: (String) -> Bool) -> [GitForm.Field] {
        remotes.map { .toggle("remote:" + $0.name, "Remote \($0.name)", isOn($0.name)) }
    }
    /// Reads a setting; nil if it is not there.
    private func setting(_ name: String, _ scope: String, git: GitCommand) async -> String? {
        guard let data = try? await git.run(["config", scope, "--null", "--get", name]) else { return nil }
        return String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
    }

    private func form(for action: GitAction) async throws -> GitForm? {
        guard let git else { throw GitError.noRepository }
        let branch = status?.head.branch ?? "HEAD", commit = subject(action.commit), main = GitMenuContext(status: status, remotes: remotes).mainRemote?.name
        let squash: [GitForm.Field] = [.toggle("squash", "Riunisci tutto in un solo commit (squash)")]
        switch action.kind {
        case .openCommit, .openIssue, .compareSelected, .compareFiles, .beginReview, .endReview, .copy, .checkoutBranch, .openTree, .filterBranch, .tagDetails,
             .continueOperation, .pickForComparison, .showWholeFile, .compareWithCurrent, .showChange, .markReviewed, .markNotReviewed, .openRemote, .openFork, .goToHead:
            return nil

        case .addTag:
            return GitForm(title: "Nuovo tag", text: "Sul commit \(commit).", confirm: "Crea tag", fields: [
                GitForm.Field(id: "name", label: "Nome", isRequired: true),
                .choice("type", "Tipo", [("annotated", "Annotated (con autore e messaggio)"), ("lightweight", "Lightweight (solo il nome)")]),
                GitForm.Field(id: "message", label: "Messaggio", hint: "Solo per un tag annotated"),
                .toggle("force", "Sostituisci il tag se esiste già")]
                + remotes.map { .toggle("remote:" + $0.name, "Poi fai push su \($0.name)") })
        case .createBranch:
            return GitForm(title: "Nuovo branch", text: "Dal commit \(commit).", confirm: "Crea branch", fields: [
                GitForm.Field(id: "name", label: "Nome", isRequired: true), .toggle("checkout", "Fai subito il checkout", true),
                .toggle("force", "Sposta qui il branch se esiste già")])
        case .checkoutCommit:
            return GitForm(title: "Checkout del commit", text: "I file torneranno a come erano in \(commit). Non sarai su nessun branch (detached HEAD): i commit fatti da lì si perdono, se prima di cambiare non crei un branch.", confirm: "Checkout")
        case .cherryPick, .revert:
            let parents = history.first { $0.id == action.commit }?.commit.parents ?? []
            let parent: [GitForm.Field] = parents.count < 2 ? [] : [.choice("parent", "Rispetto al parent", parents.enumerated().map { ("\($0.offset + 1)", "\($0.offset + 1): " + subject($0.element)) })]
            if action.kind == .cherryPick {
                return GitForm(title: "Cherry-pick", text: "Ripete su \(branch) le modifiche del commit \(commit).", confirm: "Cherry-pick",
                               fields: parent + [.toggle("origin", "Scrivi nel messaggio il commit di origine (-x)"), .toggle("noCommit", "Non creare il commit")])
            }
            return GitForm(title: "Revert", text: "Crea su \(branch) un commit che annulla le modifiche di \(commit).", confirm: "Revert", fields: parent)
        case .drop:
            return GitForm(title: "Elimina commit", text: "Toglie \(commit) da \(branch) e riscrive i commit successivi. Se li hai già inviati al remote, servirà un push forzato.", confirm: "Elimina commit", isDestructive: true)
        case .merge:
            return GitForm(title: "Merge in \(branch)", text: "Unisce \(try action.reference == nil ? "il commit \(commit)" : reference(action).name) a \(branch).", confirm: "Merge",
                           fields: [.toggle("noFF", "Crea un merge commit anche se basta un fast-forward", true)] + squash + [.toggle("noCommit", "Non creare il commit")])
        case .rebase:
            return GitForm(title: "Rebase di \(branch)", text: "Ripete i commit di \(branch) a partire da \(try action.reference == nil ? commit : reference(action).name), riscrivendoli. Se li hai già inviati al remote, servirà un push forzato.", confirm: "Rebase",
                           fields: [.toggle("interactive", "Interattivo, nel terminale"), .toggle("ignoreDate", "Dai ai commit la data di adesso")])
        case .reset:
            return GitForm(title: "Reset di \(branch)", text: "Sposta \(branch) su \(commit). I commit successivi escono dal branch.", confirm: "Reset", isDestructive: true, fields: [
                .choice("mode", "Modifiche", [("mixed", "Mixed: restano nei file, unstaged"), ("soft", "Soft: restano nei file, staged"), ("hard", "Hard: si perdono, anche quelle non committate")])])

        case .renameBranch:
            let r = try reference(action)
            return GitForm(title: "Rinomina branch", text: "Il branch sul remote, se c'è, mantiene il suo nome.", confirm: "Rinomina", fields: [GitForm.Field(id: "name", label: "Nome", value: r.name, isRequired: true)])
        case .deleteBranch:
            let r = try reference(action)
            let copies = remotes.filter { remote in references.contains { $0.kind == .remoteBranch && $0.name == "\(remote.name)/\(r.name)" } }
            return GitForm(title: "Elimina branch", text: "Elimina il branch locale \(r.name).", confirm: "Elimina", isDestructive: true,
                           fields: [.toggle("force", "Elimina anche se ha commit che non sono altrove (si perdono)")]
                               + copies.map { .toggle("remote:" + $0.name, "Elimina anche da \($0.name), per tutti") })
        case .pushBranch:
            let r = try reference(action)
            return GitForm(title: "Push di \(r.name)", confirm: "Push", fields: remoteToggles { $0 == main } + [
                .toggle("upstream", "Collega il branch a quello remoto (set upstream)", true),
                .choice("mode", "Modo", [("normal", "Normale"), ("force-with-lease", "Forzato, se nessuno ha aggiunto altro (force with lease)"), ("force", "Forzato: può cancellare il lavoro di altri")])])
        case .createPullRequest:
            let r = try reference(action), sites = remotes.filter { GitSite(remote: $0.url, provider: links.provider)?.provider != nil }
            let source = try r.kind == .remoteBranch ? split(r).remote : sites.first { $0.name == main }?.name ?? sites.first?.name ?? ""
            let target = (try? await git.run(["rev-parse", "--abbrev-ref", "refs/remotes/\(source)/HEAD"])).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            let options = sites.map { ($0.name, $0.name) }
            return GitForm(title: "Crea pull request", text: "Apre nel browser la pagina per proporre \(r.name): la pull request si crea da lì.", confirm: "Apri pagina",
                           fields: (r.kind == .branch ? [.choice("source", "Dal remote", options, source), .toggle("push", "Prima fai push del branch", true)] : [])
                               + [.choice("destination", "Verso il remote", options, source),
                                  GitForm.Field(id: "target", label: "Nel branch", value: target.flatMap { $0.hasPrefix(source + "/") ? String($0.dropFirst(source.count + 1)) : nil } ?? "main", isRequired: true)])
        case .archive:
            return GitForm(title: "Crea archivio", text: "Salva nella cartella Download i file di \(try reference(action).name).", confirm: "Crea",
                           fields: [.choice("format", "Formato", [("zip", "ZIP"), ("tar", "TAR")])])
        case .checkoutRemoteBranch:
            let r = try reference(action), name = try split(r).branch
            if references.contains(where: { $0.kind == .branch && $0.name == name }) {
                return GitForm(title: "Checkout di \(r.name)", text: "Il branch locale \(name) esiste già: se lasci questo nome passerai a quello.", confirm: "Checkout", fields: [
                    GitForm.Field(id: "name", label: "Branch locale", value: name, isRequired: true), .toggle("pull", "Poi aggiornalo con un pull (solo fast-forward)", true)])
            }
            return GitForm(title: "Checkout di \(r.name)", text: "Crea un branch locale collegato a quello remoto.", confirm: "Checkout", fields: [GitForm.Field(id: "name", label: "Branch locale", value: name, isRequired: true)])
        case .deleteRemoteBranch:
            let r = try split(try reference(action))
            return GitForm(title: "Elimina branch remoto", text: "Elimina \(r.branch) da \(r.remote), per tutti quelli che lo usano.", confirm: "Elimina", isDestructive: true)
        case .fetchInto:
            let name = try split(try reference(action)).branch
            return GitForm(title: "Fetch in un branch locale", text: "Porta nel branch locale i commit di \(try reference(action).name), senza fare il checkout.", confirm: "Fetch", fields: [
                GitForm.Field(id: "name", label: "Branch locale", value: name, isRequired: true), .toggle("force", "Anche se non è un fast-forward: i commit solo locali si perdono")])
        case .pullInto:
            return GitForm(title: "Pull in \(branch)", text: "Scarica \(try reference(action).name) e lo unisce a \(branch).", confirm: "Pull",
                           fields: [.toggle("noFF", "Crea un merge commit anche se basta un fast-forward")] + squash)

        case .pushTag:
            return GitForm(title: "Push del tag \(try reference(action).name)", confirm: "Push", fields: remoteToggles { $0 == main })
        case .deleteTag:
            return GitForm(title: "Elimina tag", text: "Elimina il tag \(try reference(action).name).", confirm: "Elimina", isDestructive: true,
                           fields: remotes.map { .toggle("remote:" + $0.name, "Elimina anche da \($0.name), per tutti") })

        case .applyStash, .popStash:
            return GitForm(title: action.kind == .popStash ? "Applica ed elimina stash" : "Applica stash", text: "Rimette nei file le modifiche di \(commit).", confirm: "Applica",
                           fields: [.toggle("index", "Ripristina anche quali erano staged")])
        case .branchFromStash:
            return GitForm(title: "Nuovo branch dallo stash", text: "Crea un branch dal commit su cui era stato fatto lo stash, ne fa il checkout, applica lo stash e lo elimina.", confirm: "Crea branch",
                           fields: [GitForm.Field(id: "name", label: "Nome", isRequired: true)])
        case .dropStash:
            return GitForm(title: "Elimina stash", text: "Le modifiche di \(commit) andranno perse.", confirm: "Elimina", isDestructive: true)
        case .stashChanges:
            return GitForm(title: "Metti da parte le modifiche", text: "Le modifiche non committate escono dai file e restano in uno stash, da cui si possono riprendere.", confirm: "Crea stash", fields: [
                GitForm.Field(id: "message", label: "Messaggio", hint: "Facoltativo"), .toggle("untracked", "Includi i file nuovi", true)])
        case .resetChanges:
            return GitForm(title: "Annulla le modifiche", confirm: "Reset", isDestructive: true, fields: [
                .choice("mode", "Modifiche", [("mixed", "Mixed: restano nei file, unstaged"), ("hard", "Hard: si perdono, tranne i file nuovi")])])
        case .cleanFiles:
            return GitForm(title: "Elimina i file nuovi", text: "Cancella dal disco, senza passare dal Cestino, i file che Git non conosce ancora. Quelli ignorati restano.", confirm: "Elimina file", isDestructive: true,
                           fields: [.toggle("directories", "Anche le cartelle nuove", true)])
        case .skipOperation:
            return GitForm(title: "Salta questo commit", text: "Le modifiche del commit a cui si è fermata l'operazione non verranno applicate.", confirm: "Salta", isDestructive: true)
        case .abortOperation:
            let name = status?.operation?.label ?? "Operazione"
            return GitForm(title: "Interrompi \(name.lowercased())", text: "Il repository torna a com'era prima. I conflitti già risolti andranno persi.", confirm: "Interrompi", isDestructive: true)
        case .restoreFile:
            return GitForm(title: "Ripristina il file", text: "\(action.value ?? "") torna a com'era in \(commit). Le modifiche non committate a questo file andranno perse.", confirm: "Ripristina", isDestructive: true)

        case .fetch:
            return GitForm(title: action.value.map { "Fetch da \($0)" } ?? "Fetch", text: "Scarica le novità senza toccare i file.", confirm: "Fetch", fields: [
                .toggle("prune", "Togli i branch remoti che non esistono più (prune)"), .toggle("pruneTags", "Togli anche i tag che non sono sul remote, compresi quelli solo locali")])
        case .addRemote, .editRemote:
            let name = action.value ?? ""
            let url = action.kind == .addRemote ? "" : await setting("remote.\(name).url", "--local", git: git) ?? ""
            let push = action.kind == .addRemote ? "" : await setting("remote.\(name).pushurl", "--local", git: git) ?? ""
            return GitForm(title: action.kind == .addRemote ? "Aggiungi remote" : "Modifica remote", confirm: action.kind == .addRemote ? "Aggiungi" : "Salva", fields: [
                GitForm.Field(id: "name", label: "Nome", value: action.kind == .addRemote && remotes.isEmpty ? "origin" : name, isRequired: true),
                GitForm.Field(id: "url", label: "Indirizzo", value: url, isRequired: true),
                GitForm.Field(id: "pushURL", label: "Indirizzo per il push", value: push, hint: "Solo se è diverso")] + (action.kind == .addRemote ? [.toggle("fetch", "Fai subito un fetch", true)] : []))
        case .pruneRemote:
            return GitForm(title: "Prune di \(action.value ?? "")", text: "Toglie dal grafo i branch remoti che sul remote non esistono più. Non tocca i branch locali.", confirm: "Prune")
        case .deleteRemote:
            return GitForm(title: "Elimina remote", text: "Toglie \(action.value ?? "") da questo repository, con i suoi branch remoti. Sul server non cambia nulla.", confirm: "Elimina", isDestructive: true)
        case .localUser, .globalUser:
            let scope = action.kind == .localUser ? "--local" : "--global"
            return GitForm(title: "Autore dei commit", text: action.kind == .localUser ? "Solo per questo repository. I campi vuoti seguono la configurazione generale." : "Per tutti i repository che non hanno un autore proprio.", confirm: "Salva", fields: [
                GitForm.Field(id: "name", label: "Nome", value: await setting("user.name", scope, git: git) ?? ""),
                GitForm.Field(id: "email", label: "Email", value: await setting("user.email", scope, git: git) ?? "")])
        case .links:
            return GitForm(title: "Sito e issue", text: "Servono solo se l'app non riconosce da sola il sito del remote, o se le issue sono altrove.", confirm: "Salva", fields: [
                .choice("provider", "Sito", [("", "Riconosci dall'indirizzo")] + GitSite.Provider.allCases.map { ($0.rawValue, $0.label) }, links.provider),
                GitForm.Field(id: "issuePattern", label: "Come sono scritte le issue", value: links.issuePattern, hint: "Espressione regolare, per esempio #(\\d+)"),
                GitForm.Field(id: "issueURL", label: "Indirizzo delle issue", value: links.issueURL, hint: "$1 sta per il numero, per esempio https://esempio.it/issue/$1")])
        }
    }

    // MARK: Doing

    /// A name written by the user or by whoever made the repository: one that starts with a hyphen would be an option of Git.
    private nonisolated static func safe(_ text: String?) throws -> String {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { throw GitError.refused("Manca un nome.") }
        guard !text.hasPrefix("-"), !text.contains("\0") else { throw GitError.refused("“\(text)” non è un nome valido: inizia con un trattino.") }
        return text
    }

    /// `head` is the one of the form. It goes on even if the view is closed, because Git must not be stopped halfway.
    func perform(_ action: GitAction, values: [String: String], head: String?) async throws -> GitOutcome {
        if let outcome = try immediate(action, values) { return outcome }
        guard let git, let root = repository?.root else { throw GitError.noRepository }
        guard !isBusy(root) else { throw GitError.refused("È già in corso un'altra operazione su questo repository.") }
        actions[root] = Self.title(action.kind)
        Self.working.insert(root)
        let fetching = fetches[root]
        let references = references, remotes = remotes, stashes = stashes, links = links
        let operation = status?.operation
        let task = Task { () throws -> GitOutcome in
            await fetching?.value // both write the remote branches
            if let head {
                let now = GitParser.status(try await git.run(["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=no"])).head
                guard Self.place(now) == head else { throw GitError.refused("Nel frattempo il branch corrente è cambiato: controlla il grafo e riprova.") }
            }
            return try await Runner(git: git, root: root, references: references, remotes: remotes, stashes: stashes, links: links, operation: operation, values: values).run(action)
        }
        defer {
            actions[root] = nil
            Self.working.remove(root)
            chatFinished(in: root) // reads the repository again, if it is still on screen
        }
        do { return try await task.value } catch { throw GitError.refused(GitCommand.explanation(of: error)) }
    }

    private static func title(_ kind: GitAction.Kind) -> String {
        switch kind {
        case .merge: "Merge in corso…"
        case .rebase, .drop: "Rebase in corso…"
        case .pushBranch, .pushTag, .createPullRequest: "Push in corso…"
        case .pullInto: "Pull in corso…"
        case .fetch, .fetchInto: "Fetch in corso…"
        default: "Operazione in corso…"
        }
    }

    /// What changes nothing in the repository.
    private func immediate(_ action: GitAction, _ values: [String: String]) throws -> GitOutcome? {
        func open(_ url: String?) throws -> GitOutcome {
            guard let url else { throw GitError.refused("Il sito del remote non è tra quelli conosciuti: puoi sceglierlo in Sito e issue, nel menu Repository della barra.") }
            return .open(url)
        }
        let context = context()
        switch action.kind {
        case .pickForComparison: break // kept by the phone
        case .copy: return .copy(action.value ?? "")
        case .openIssue: return try open(action.value)
        case .openRemote: return try open(context.site(action.value)?.base)
        case .openFork: return try open(context.site(action.value)?.fork)
        case .compareSelected: compare(action.commit ?? "", with: selectedCommit)
        case .compareFiles: compare(action.commit ?? "", with: nil)
        case .filterBranch:
            guard let id = action.reference else { break }
            setFilter(branchFilter.contains(id) ? branchFilter.subtracting([id]) : [id])
        case .showWholeFile: showWholeFile(action.value ?? "")
        case .compareWithCurrent: compareWithCurrent(action.value ?? "")
        case .showChange: showChange(action.value ?? "")
        case .goToHead: if let head = status?.head.commit { reveal(head) }
        case .beginReview:
            guard let id = action.commit else { break }
            reviews[id] = []
            if selectedCommit == id, commit?.comparedWith == nil { saveReviews() } else { endComparison(); selectedCommit = id; saveReviews() }
            if let commit, commit.id == id, let file = commit.files.first(where: { $0.id == selectedFile }) { markReviewed(file.path, in: commit) }
        case .endReview:
            reviews[action.commit ?? ""] = nil
            saveReviews()
        case .markReviewed, .markNotReviewed:
            guard let id = action.commit, let path = action.value, reviews[id] != nil else { break }
            if action.kind == .markReviewed { reviews[id]?.insert(path) } else { reviews[id]?.remove(path) }
            saveReviews()
        case .links:
            guard let root = repository?.root else { break }
            let pattern = values["issuePattern"] ?? "", url = values["issueURL"]?.trimmingCharacters(in: .whitespaces) ?? ""
            guard pattern.isEmpty || (try? NSRegularExpression(pattern: pattern)) != nil else { throw GitError.refused("L'espressione regolare non è valida.") }
            guard url.isEmpty || url.hasPrefix("https://") || url.hasPrefix("http://") else { throw GitError.refused("L'indirizzo delle issue deve iniziare con https://") }
            var all = records.dictionary(forKey: Self.linksKey) ?? [:]
            all[root] = ["provider": values["provider"] ?? "", "issuePattern": pattern, "issueURL": url]
            records.set(all, forKey: Self.linksKey)
            records.synchronize() // on Windows they would be lost when the engine ends
        default: return nil
        }
        return GitOutcome.none
    }

    private static let linksKey = "gitLinks", reviewsKey = "gitReviews"

    /// By root, in the preferences.
    private var links: GitLinks {
        guard let root = repository?.root, let saved = records.dictionary(forKey: Self.linksKey)?[root] as? [String: String] else { return GitLinks() }
        return GitLinks(provider: saved["provider"] ?? "", issuePattern: saved["issuePattern"] ?? "", issueURL: saved["issueURL"] ?? "")
    }

    // MARK: Reviews

    /// Whether a commit under review still has this file to be seen.
    func needsReview(_ file: GitChange) -> Bool {
        guard let commit, commit.comparedWith == nil, let seen = reviews[commit.id] else { return false }
        return !seen.contains(file.path)
    }

    /// Showing a file is enough to have seen it.
    func markReviewed(_ path: String, in commit: GitCommitDetail) {
        guard commit.comparedWith == nil, reviews[commit.id]?.contains(path) == false else { return }
        reviews[commit.id]?.insert(path)
        saveReviews()
    }

    private func saveReviews() {
        let old = records.dictionary(forKey: Self.reviewsKey) as? [String: [String: Any]] ?? [:]
        let saved = Dictionary(uniqueKeysWithValues: reviews.map { id, files in
            (id, ["files": files.sorted(), "date": old[id]?["files"] as? [String] == files.sorted() ? old[id]?["date"] ?? 0 : Date.now.timeIntervalSince1970] as [String: Any])
        })
        records.set(saved, forKey: Self.reviewsKey)
        records.synchronize()
    }

    /// Those left alone for three months are forgotten.
    static func savedReviews(_ defaults: UserDefaults) -> [String: Set<String>] {
        let limit = Date.now.timeIntervalSince1970 - 90 * 86_400
        return (defaults.dictionary(forKey: reviewsKey) as? [String: [String: Any]] ?? [:])
            .filter { ($0.value["date"] as? Double ?? 0) > limit }
            .mapValues { Set($0["files"] as? [String] ?? []) }
    }

    // MARK: Commands

    /// The commands of one action, away from the main thread, on what the repository was when the user chose it.
    private struct Runner: Sendable {
        let git: GitCommand
        let root: String
        let references: [GitReference]
        let remotes: [GitRemote]
        let stashes: [GitStash]
        let links: GitLinks
        let operation: GitStatus.Operation?
        let values: [String: String]

        private func isOn(_ name: String) -> Bool { values[name] == "true" }
        private func name(_ field: String = "name") throws -> String { try GitStore.safe(values[field]) }
        /// Checked by Git itself, before anything is done.
        private func branchName(_ field: String = "name") async throws -> String {
            let name = try name(field)
            guard (try? await git.run(["check-ref-format", "refs/heads/" + name])) != nil else { throw GitError.refused("“\(name)” non è un nome valido per un branch o un tag.") }
            return name
        }
        private var chosenRemotes: [String] { remotes.map(\.name).filter { isOn("remote:" + $0) } }
        private func chosenRemotesOrFail() throws -> [String] {
            let names = chosenRemotes
            guard !names.isEmpty else { throw GitError.refused("Scegli almeno un remote.") }
            return try names.map(GitStore.safe)
        }
        private func reference(_ action: GitAction) throws -> GitReference {
            guard let found = references.first(where: { $0.id == action.reference }) else { throw GitError.refused("Il branch o il tag non esiste più.") }
            return found
        }
        private func split(_ r: GitReference) throws -> (remote: String, branch: String) {
            guard let parts = GitMenuContext(remotes: remotes).remote(of: r.name) else { throw GitError.refused("Il remote di \(r.name) non è configurato.") }
            return (try GitStore.safe(parts.remote), parts.branch)
        }
        private func full(_ r: GitReference) -> String {
            switch r.kind {
            case .branch: "refs/heads/" + r.name
            case .remoteBranch: "refs/remotes/" + r.name
            case .tag: "refs/tags/" + r.name
            case .stash: r.target
            }
        }
        /// The short name, which Git writes in the messages, unless it could mean something else.
        private func revision(_ action: GitAction) throws -> String {
            guard action.reference != nil else { return try GitStore.safe(action.commit) }
            let r = try reference(action)
            return r.name.hasPrefix("-") || references.contains(where: { $0.name == r.name && $0.id != r.id }) ? full(r) : r.name
        }
        /// The number of a stash changes when another one is made or removed: it is looked up again by its commit.
        private func stash(_ action: GitAction) async throws -> String {
            let now = GitParser.stashes(try await git.run(["stash", "list", "-z", "--no-color", "--format=%H%x1f%P%x1f%an%x1f%ct%x1f%gs"]))
            guard let found = now.first(where: { $0.commit.id == action.commit }) else { throw GitError.refused("Lo stash non esiste più.") }
            return found.commit.references[0].name
        }
        /// After a squash the changes are only staged.
        private func commitSquash(_ message: String) async throws {
            guard (try? await git.run(["diff", "--cached", "--quiet"] + GitCommand.diffOptions)) == nil else { return }
            try await git.act(["commit", "-m", message])
        }

        func run(_ action: GitAction) async throws -> GitOutcome {
            switch action.kind {
            case .openCommit:
                let id = try GitStore.safe(action.commit)
                let holders = GitParser.references(try await git.run(["for-each-ref", "--contains", id, "--format=%(refname)%1f%(objectname)%1f%1f", "refs/remotes"]), branch: nil)
                let context = GitMenuContext(remotes: remotes, links: links)
                let names = holders.compactMap { context.remote(of: $0.name)?.remote }
                guard let remote = names.first(where: { $0 == "origin" }) ?? names.first else {
                    throw GitError.refused("Il commit non è ancora sul remote: prima serve un push.")
                }
                guard let url = context.site(remote)?.commit(id) else { throw GitError.refused("Il sito del remote \(remote) non è tra quelli conosciuti.") }
                return .open(url)
            case .openTree:
                let r = try reference(action), context = GitMenuContext(remotes: remotes, links: links)
                let place: (remote: String?, branch: String)
                switch r.kind {
                case .remoteBranch: let parts = try split(r); place = (parts.remote, parts.branch)
                case .branch:
                    let copies = references.filter { $0.kind == .remoteBranch }.compactMap { context.remote(of: $0.name) }.filter { $0.branch == r.name }
                    guard let copy = copies.first(where: { $0.remote == "origin" }) ?? copies.first else { throw GitError.refused("Il branch non è ancora sul remote: prima serve un push.") }
                    place = (copy.remote, copy.branch)
                default: place = (nil, r.name)
                }
                guard let url = context.site(place.remote)?.tree(place.branch) else { throw GitError.refused("Il sito del remote non è tra quelli conosciuti.") }
                return .open(url)

            case .addTag:
                let name = try await branchName(), id = try GitStore.safe(action.commit), message = values["message"] ?? ""
                let isAnnotated = values["type"] != "lightweight", force = isOn("force") ? ["--force"] : []
                if isAnnotated, message.trimmingCharacters(in: .whitespaces).isEmpty { throw GitError.refused("Scegli un messaggio: un tag annotated non può farne a meno.") }
                // tag.gpgSign and the rest of the configuration of the user decide whether it is signed.
                try await git.act(["tag"] + force + (isAnnotated ? ["--annotate", "--message=" + message] : ["--no-sign"]) + [name, id])
                for remote in chosenRemotes { try await git.act(["push"] + force + [try GitStore.safe(remote), "refs/tags/\(name)"]) }
            case .createBranch:
                let name = try await branchName(), id = try GitStore.safe(action.commit)
                try await git.act(isOn("checkout") ? ["checkout", isOn("force") ? "-B" : "-b", name, id] : ["branch"] + (isOn("force") ? ["--force"] : []) + [name, id])
            case .checkoutCommit: try await git.act(["checkout", "--detach", try GitStore.safe(action.commit)])
            case .cherryPick, .revert:
                let parent = values["parent"].flatMap(Int.init).map { ["--mainline", "\($0)"] } ?? []
                let options = action.kind == .revert ? ["revert", "--no-edit"] : ["cherry-pick"] + (isOn("origin") ? ["-x"] : []) + (isOn("noCommit") ? ["--no-commit"] : [])
                try await git.act(options + parent + [try GitStore.safe(action.commit)])
            case .drop:
                let id = try GitStore.safe(action.commit)
                try await git.act(["rebase", "--onto", id + "^", id])
            case .merge:
                let target = try revision(action)
                if isOn("squash") {
                    try await git.act(["merge", "--squash", target])
                    if !isOn("noCommit") { try await commitSquash(action.reference == nil ? "Merge commit '\(target)' (squash)" : "Merge '\(try reference(action).name)' (squash)") }
                } else {
                    // Without --no-ff a fast-forward has no commit to hold back.
                    try await git.act(["merge"] + (isOn("noFF") ? ["--no-ff"] : []) + (isOn("noCommit") ? ["--no-commit"] : []) + [target])
                }
            case .rebase:
                let target = try revision(action)
                if isOn("interactive") { return .terminal(program: git.binary, arguments: ["rebase", "--interactive", target], directory: Paths.native(root)) }
                try await git.act(["rebase"] + (isOn("ignoreDate") ? ["--ignore-date"] : []) + [target])
            case .reset, .resetChanges:
                let mode = values["mode"] ?? "mixed"
                guard ["soft", "mixed", "hard"].contains(mode) else { throw GitError.refused("Scegli un modo.") }
                try await git.act(["reset", "--" + mode, action.kind == .reset ? try GitStore.safe(action.commit) : "HEAD"])

            case .checkoutBranch: try await git.act(["checkout", try GitStore.safe(try reference(action).name), "--"])
            case .renameBranch: try await git.act(["branch", "--move", try GitStore.safe(try reference(action).name), try await branchName()])
            case .deleteBranch:
                let r = try reference(action)
                try await git.act(["branch", isOn("force") ? "-D" : "-d", "--", r.name])
                for remote in chosenRemotes { try await delete(r.name, from: remote) }
            case .pushBranch:
                let r = try reference(action), mode = values["mode"] ?? "normal"
                guard ["normal", "force", "force-with-lease"].contains(mode) else { throw GitError.refused("Scegli un modo.") }
                for remote in try chosenRemotesOrFail() {
                    try await git.act(["push"] + (isOn("upstream") ? ["--set-upstream"] : []) + (mode == "normal" ? [] : ["--" + mode]) + [remote, full(r)])
                }
            case .createPullRequest:
                let r = try reference(action), context = GitMenuContext(remotes: remotes, links: links)
                let source = try r.kind == .remoteBranch ? split(r) : (try GitStore.safe(values["source"]), r.name)
                guard let from = context.site(source.0), let to = context.site(try GitStore.safe(values["destination"])),
                      let url = from.pullRequest(from: source.1, to: try name("target"), of: to) else { throw GitError.refused("Il sito del remote non è tra quelli conosciuti.") }
                if r.kind == .branch, isOn("push") { try await git.act(["push", "--set-upstream", source.0, full(r)]) }
                return .open(url)
            case .archive:
                let r = try reference(action), format = values["format"] == "tar" ? "tar" : "zip"
                let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
                let title = "\(URL(fileURLWithPath: root).lastPathComponent)-\(r.name)".map { "/\\:*?\"<>|".contains($0) ? "-" : String($0) }.joined()
                var file = folder.appendingPathComponent("\(title).\(format)"), number = 2
                while FileManager.default.fileExists(atPath: file.path) { file = folder.appendingPathComponent("\(title) \(number).\(format)"); number += 1 }
                try await git.act(["archive", "--format=" + format, "--output=" + Paths.native(file), full(r)])
                return .reveal(Paths.native(file))
            case .checkoutRemoteBranch:
                let r = try reference(action), parts = try split(r), name = try await branchName()
                if references.contains(where: { $0.kind == .branch && $0.name == name }) {
                    try await git.act(["checkout", name, "--"])
                    if isOn("pull") { try await git.act(["pull", "--no-rebase", "--ff-only", parts.remote, "refs/heads/" + parts.branch]) }
                } else {
                    try await git.act(["checkout", "-b", name, "--track", full(r)])
                }
            case .deleteRemoteBranch:
                let parts = try split(try reference(action))
                try await delete(parts.branch, from: parts.remote)
            case .fetchInto:
                let parts = try split(try reference(action))
                try await git.act(["fetch"] + (isOn("force") ? ["--force"] : []) + [parts.remote, "refs/heads/\(parts.branch):refs/heads/\(try await branchName())"])
            case .pullInto:
                let parts = try split(try reference(action))
                try await git.act(["pull", "--no-rebase"] + (isOn("squash") ? ["--squash"] : isOn("noFF") ? ["--no-ff"] : ["--ff"]) + [parts.remote, "refs/heads/" + parts.branch])
                if isOn("squash") { try await commitSquash("Merge '\(parts.remote)/\(parts.branch)' (squash)") }

            case .tagDetails:
                let r = try reference(action)
                let text = String(decoding: try await git.run(["for-each-ref", "--format=%(taggername) %(taggeremail)%0a%(taggerdate:format:%d/%m/%Y, %H:%M)%0a%0a%(contents)", full(r)]), as: UTF8.self)
                return .message(title: "Tag \(r.name)", text: text.trimmingCharacters(in: .whitespacesAndNewlines))
            case .pushTag:
                let r = try reference(action)
                for remote in try chosenRemotesOrFail() { try await git.act(["push", remote, full(r)]) }
            case .deleteTag:
                let r = try reference(action)
                for remote in chosenRemotes { try await git.act(["push", try GitStore.safe(remote), "--delete", full(r)]) }
                try await git.act(["tag", "--delete", "--", r.name])

            case .applyStash, .popStash:
                try await git.act(["stash", action.kind == .popStash ? "pop" : "apply"] + (isOn("index") ? ["--index"] : []) + [try await stash(action)])
            case .branchFromStash: try await git.act(["stash", "branch", try await branchName(), try await stash(action)])
            case .dropStash: try await git.act(["stash", "drop", try await stash(action)])
            case .stashChanges:
                let message = (values["message"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let output = try await git.act(["stash", "push"] + (isOn("untracked") ? ["--include-untracked"] : []) + (message.isEmpty ? [] : ["--message=" + message]))
                if output.contains("No local changes") { throw GitError.refused("Non c'è niente da mettere da parte.") }
            case .cleanFiles: try await git.act(["clean", isOn("directories") ? "-fd" : "-f"])
            case .continueOperation, .skipOperation, .abortOperation:
                guard let operation else { throw GitError.refused("Non c'è nessuna operazione in corso.") }
                let step = action.kind == .continueOperation ? "--continue" : action.kind == .skipOperation ? "--skip" : "--abort"
                try await git.act(operation == .bisect ? ["bisect", "reset"] : [operation.command, step])
            case .restoreFile:
                guard let path = action.value else { break }
                // A name may hold characters that Git would take for a pattern.
                try await git.act(["--literal-pathspecs", "checkout", try GitStore.safe(action.commit), "--", path])

            case .fetch:
                let prune = isOn("prune") ? ["--prune"] : [], tags = isOn("pruneTags") ? ["--prune", "--prune-tags"] : []
                // --prune-tags does nothing together with --all.
                let names = try action.value.map { [try GitStore.safe($0)] } ?? remotes.map { try GitStore.safe($0.name) }
                for name in names { try await git.act(["fetch"] + (tags.isEmpty ? prune : tags) + [name]) }
            case .addRemote:
                let new = try name(), url = try name("url"), push = (values["pushURL"] ?? "").trimmingCharacters(in: .whitespaces)
                try await git.act(["remote", "add", new, url])
                if !push.isEmpty { try await git.act(["remote", "set-url", "--push", new, try GitStore.safe(push)]) }
                if isOn("fetch") { try await git.act(["fetch", new]) }
            case .editRemote:
                let old = try GitStore.safe(action.value), new = try name(), push = (values["pushURL"] ?? "").trimmingCharacters(in: .whitespaces)
                let url = try name("url")
                if new != old { try await git.act(["remote", "rename", old, new]) }
                try await git.act(["remote", "set-url", new, url])
                if push.isEmpty { try await unset("remote.\(new).pushurl", "--local") } else { try await git.act(["remote", "set-url", "--push", new, try GitStore.safe(push)]) }
            case .pruneRemote: try await git.act(["remote", "prune", try GitStore.safe(action.value)])
            case .deleteRemote: try await git.act(["remote", "remove", try GitStore.safe(action.value)])
            case .localUser, .globalUser:
                let scope = action.kind == .localUser ? "--local" : "--global"
                for field in ["name", "email"] {
                    let value = (values[field] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if value.isEmpty { try await unset("user." + field, scope) } else { try await git.act(["config", scope, "user." + field, try GitStore.safe(value)]) }
                }
            default: break // done by `immediate`
            }
            return .none
        }

        private func unset(_ setting: String, _ scope: String) async throws {
            guard (try? await git.run(["config", scope, "--get-all", setting])) != nil else { return } // not there
            try await git.act(["config", scope, "--unset-all", setting])
        }

        /// Someone else may have deleted it already: then only the local trace is left.
        private func delete(_ branch: String, from remote: String) async throws {
            let remote = try GitStore.safe(remote)
            do { try await git.act(["push", remote, "--delete", "refs/heads/" + branch]) } catch GitError.failed(let text) where text.contains("remote ref does not exist") {
                try await git.act(["branch", "--delete", "--remotes", "--", "\(remote)/\(branch)"])
            }
        }
    }
}
