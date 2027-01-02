import Foundation

// What can be done on the steps of the graph, on the files and on the repository. Menus and forms are described here and in
// `GitActions` once: the Mac, Windows and the iPhone only draw them. See contracts/git-actions.md of specs/013-git-actions.

// MARK: - Menus

/// What the menus depend on.
struct GitMenuContext {
    var status: GitStatus?
    var remotes: [GitRemote] = []
    var links = GitLinks()
    var selected: String?
    /// Where no step stays selected, as on a phone, the first one of a comparison is chosen from the menu.
    var picksForComparison = false
    var filter: Set<String> = []
    var reviewed: Set<String> = []
    /// Whether the commit of the menu can be removed leaving a straight line.
    var canDrop = false

    var branch: String? { status?.head.branch }

    func site(_ remote: String? = nil) -> GitSite? {
        let found = remote.flatMap { name in remotes.first { $0.name == name } } ?? mainRemote
        return found.flatMap { GitSite(remote: $0.url, provider: links.provider) }
    }
    /// The one of the current branch, then `origin`, then the first.
    var mainRemote: GitRemote? {
        let upstream = status?.upstream.flatMap { remote(of: $0.name)?.remote }
        return remotes.first { $0.name == upstream } ?? remotes.first { $0.name == "origin" } ?? remotes.first
    }
    /// `origin/some/branch`: also the name of a remote may hold a slash.
    func remote(of name: String) -> (remote: String, branch: String)? {
        remotes.map(\.name).filter { name.hasPrefix($0 + "/") }.max { $0.count < $1.count }.map { ($0, String(name.dropFirst($0.count + 1))) }
    }
}

enum GitMenu {
    private static func item(_ title: String, _ symbol: String?, _ kind: GitAction.Kind, commit: String? = nil, reference: GitReference? = nil,
                             value: String? = nil, isDestructive: Bool = false) -> GitMenuItem {
        GitMenuItem(title: title, symbol: symbol, isDestructive: isDestructive,
                    content: .action(GitAction(kind: kind, commit: commit, reference: reference?.id, value: value)))
    }
    private static func submenu(_ title: String, _ symbol: String?, _ items: [GitMenuItem]) -> GitMenuItem {
        GitMenuItem(title: title, symbol: symbol, content: .submenu(items))
    }
    /// Groups that are empty leave no line behind.
    private static func joined(_ groups: [[GitMenuItem]]) -> [GitMenuItem] { Array(groups.filter { !$0.isEmpty }.joined(separator: [.divider])) }

    static func commit(_ commit: GitCommit, _ c: GitMenuContext) -> [GitMenuItem] {
        if let stash = commit.references.first(where: { $0.kind == .stash }) { return self.stash(stash, commit, c) }
        let id = commit.id, target = c.branch ?? "HEAD", isHead = c.status?.head.commit == id
        var page: [GitMenuItem] = []
        if let site = c.site() {
            if site.commit(id) != nil { page.append(item("Apri il commit su \(site.provider?.label ?? "")", "globe", .openCommit, commit: id)) }
            page.append(item("Apri il repository remoto", "globe", .openRemote))
        }
        page += GitSite.issues(in: commit.subject, links: c.links, site: c.site()).map { item("Apri issue \($0.name)", "globe", .openIssue, value: $0.url) }
        var move = [item("Checkout di questo commit…", "arrow.uturn.backward", .checkoutCommit, commit: id),
                    item("Cherry-pick su \(target)…", "plus.square.on.square", .cherryPick, commit: id),
                    item("Revert…", "arrow.uturn.left", .revert, commit: id)]
        if c.canDrop { move.append(item("Elimina commit (drop)…", "trash", .drop, commit: id, isDestructive: true)) }
        var join: [GitMenuItem] = []
        if !isHead {
            join = [item("Merge in \(target)…", "arrow.triangle.merge", .merge, commit: id),
                    item("Rebase di \(target) su questo commit…", "arrow.triangle.branch", .rebase, commit: id),
                    item("Reset di \(target) a questo commit…", "arrow.counterclockwise", .reset, commit: id, isDestructive: true)]
        } else {
            join = [item("Reset di \(target) a questo commit…", "arrow.counterclockwise", .reset, commit: id, isDestructive: true)]
        }
        return joined([
            commit.references.map { submenu($0.name, symbol($0.kind), reference($0, c)) },
            page,
            [item("Nuovo branch da qui…", "arrow.triangle.branch", .createBranch, commit: id), item("Nuovo tag…", "tag", .addTag, commit: id)],
            move, join, look(commit, c),
            [item("Copia hash", "doc.on.doc", .copy, value: id), item("Copia titolo", "doc.on.doc", .copy, value: commit.subject)],
        ])
    }

    /// Comparing and reviewing.
    private static func look(_ commit: GitCommit, _ c: GitMenuContext) -> [GitMenuItem] {
        var items: [GitMenuItem] = []
        if let selected = c.selected, selected != commit.id, selected != GitStore.uncommitted {
            items.append(item("Confronta con il commit selezionato (\(selected.prefix(7)))", "arrow.left.arrow.right", .compareSelected, commit: commit.id))
        }
        if c.picksForComparison { items.append(item("Scegli per il confronto", "arrow.left.arrow.right", .pickForComparison, commit: commit.id)) }
        items.append(item("Confronta con i file attuali", "arrow.left.arrow.right", .compareFiles, commit: commit.id))
        items.append(c.reviewed.contains(commit.id) ? item("Termina code review", "checklist", .endReview, commit: commit.id)
            : item("Inizia code review", "checklist", .beginReview, commit: commit.id))
        return items
    }

    private static func stash(_ stash: GitReference, _ commit: GitCommit, _ c: GitMenuContext) -> [GitMenuItem] {
        joined([
            [item("Applica stash…", "tray.and.arrow.up", .applyStash, commit: commit.id),
             item("Applica ed elimina stash (pop)…", "tray.and.arrow.up", .popStash, commit: commit.id),
             item("Nuovo branch dallo stash…", "arrow.triangle.branch", .branchFromStash, commit: commit.id)],
            [item("Elimina stash…", "trash", .dropStash, commit: commit.id, isDestructive: true)],
            look(commit, c),
            [item("Copia nome", "doc.on.doc", .copy, value: stash.name), item("Copia hash", "doc.on.doc", .copy, value: commit.id)],
        ])
    }

    static func reference(_ r: GitReference, _ c: GitMenuContext) -> [GitMenuItem] {
        let target = c.branch ?? "HEAD"
        let copy = item("Copia nome", "doc.on.doc", .copy, value: r.name)
        let archive = item("Crea archivio…", "archivebox", .archive, reference: r)
        let filter = item(c.filter.contains(r.id) ? "Togli dal filtro del grafo" : "Mostra solo nel grafo", "line.3.horizontal.decrease", .filterBranch, reference: r)
        let join = r.isCurrent ? [] : [item("Merge in \(target)…", "arrow.triangle.merge", .merge, reference: r),
                                       item("Rebase di \(target) su \(r.name)…", "arrow.triangle.branch", .rebase, reference: r)]
        func open(_ remote: String?, _ name: String) -> [GitMenuItem] {
            guard let site = c.site(remote), site.tree(name) != nil else { return [] }
            return [item("Apri su \(site.provider?.label ?? "")", "globe", .openTree, reference: r)]
        }
        let issues = GitSite.issues(in: r.name, links: c.links, site: c.site()).map { item("Apri issue \($0.name)", "globe", .openIssue, value: $0.url) }
        switch r.kind {
        case .branch:
            let canPropose = c.remotes.contains { c.site($0.name)?.provider != nil }
            return joined([
                r.isCurrent ? [] : [item("Checkout", "arrow.uturn.backward", .checkoutBranch, reference: r)],
                join,
                c.remotes.isEmpty ? [] : [item("Push…", "arrow.up", .pushBranch, reference: r)]
                    + (canPropose ? [item("Crea pull request…", "arrow.triangle.pull", .createPullRequest, reference: r)] : []),
                open(nil, r.name) + issues,
                [item("Rinomina…", "pencil", .renameBranch, reference: r)]
                    + (r.isCurrent ? [] : [item("Elimina…", "trash", .deleteBranch, reference: r, isDestructive: true)]),
                [filter, archive, copy],
            ])
        case .remoteBranch:
            let parts = c.remote(of: r.name)
            return joined([
                parts == nil ? [] : [item("Checkout…", "arrow.uturn.backward", .checkoutRemoteBranch, reference: r)],
                join,
                parts == nil ? [] : [item("Pull in \(target)…", "arrow.down", .pullInto, reference: r),
                                     item("Fetch in un branch locale…", "arrow.down.to.line", .fetchInto, reference: r)]
                    + (c.site(parts?.remote)?.provider == nil ? [] : [item("Crea pull request…", "arrow.triangle.pull", .createPullRequest, reference: r)]),
                parts.map { open($0.remote, $0.branch) } ?? [] + issues,
                parts == nil ? [] : [item("Elimina dal remote…", "trash", .deleteRemoteBranch, reference: r, isDestructive: true)],
                [filter, archive, copy],
            ])
        case .tag:
            return joined([
                r.isAnnotated ? [item("Dettagli", "info.circle", .tagDetails, reference: r)] : [],
                c.remotes.isEmpty ? [] : [item("Push…", "arrow.up", .pushTag, reference: r)],
                open(nil, r.name),
                [item("Elimina…", "trash", .deleteTag, reference: r, isDestructive: true)],
                [archive, copy],
            ])
        case .stash: return []
        }
    }

    static func uncommitted(_ c: GitMenuContext) -> [GitMenuItem] {
        joined([
            operation(c),
            [item("Metti da parte (stash)…", "tray.and.arrow.down", .stashChanges)],
            [item("Annulla le modifiche (reset)…", "arrow.counterclockwise", .resetChanges, isDestructive: true),
             item("Elimina i file nuovi (clean)…", "trash", .cleanFiles, isDestructive: true)],
            c.site() == nil ? [] : [item("Apri il repository remoto", "globe", .openRemote)],
        ])
    }

    /// The ways out of a merge, rebase, cherry-pick, revert or bisect that stopped halfway.
    static func operation(_ c: GitMenuContext) -> [GitMenuItem] {
        guard let operation = c.status?.operation else { return [] }
        let stop = item("Interrompi \(operation.label.lowercased())…", "xmark.circle", .abortOperation, isDestructive: true)
        if operation == .bisect { return [stop] }
        let next = item("Continua \(operation.label.lowercased())", "play", .continueOperation)
        return operation == .merge ? [next, stop] : [next, item("Salta questo commit…", "forward", .skipOperation, isDestructive: true), stop]
    }

    static func repository(_ c: GitMenuContext) -> [GitMenuItem] {
        let sites = c.remotes.filter { c.site($0.name) != nil }
        var pages: [GitMenuItem] = []
        if let main = sites.first(where: { $0.name == c.mainRemote?.name }) ?? sites.first, let site = c.site(main.name) {
            pages.append(item("Apri il repository remoto", "globe", .openRemote, value: main.name))
            if site.fork != nil { pages.append(item("Crea un fork su \(site.provider?.label ?? "")", "tuningfork", .openFork, value: main.name)) }
        }
        return joined([
            operation(c),
            pages,
            c.remotes.isEmpty ? [] : [item("Fetch…", "arrow.down.to.line", .fetch)],
            c.remotes.map { remote in
                submenu("Remote \(remote.name)", "cloud", joined([
                    c.site(remote.name) == nil ? [] : [item("Apri nel browser", "globe", .openRemote, value: remote.name)],
                    [item("Fetch…", "arrow.down.to.line", .fetch, value: remote.name), item("Togli i branch remoti che non esistono più (prune)…", "scissors", .pruneRemote, value: remote.name)],
                    [item("Modifica…", "pencil", .editRemote, value: remote.name), item("Elimina…", "trash", .deleteRemote, value: remote.name, isDestructive: true)],
                ]))
            } + [item("Aggiungi remote…", "plus", .addRemote)],
            [item("Autore dei commit in questo repository…", "person", .localUser), item("Autore dei commit in tutti i repository…", "person.2", .globalUser),
             item("Sito e issue…", "link", .links)],
            c.status?.head.commit == nil ? [] : [item("Vai al commit corrente", "scope", .goToHead)],
        ])
    }

    /// A file of a commit or of a comparison. `commit` is the side where the file is as the list shows it, nil for the files on disk.
    static func file(_ file: GitChange, commit: String?, isComparison: Bool, review: Bool?, absolutePath: String?) -> [GitMenuItem] {
        let exists = file.kind != .deleted && file.kind != .submodule && file.kind != .nestedRepository
        return joined([
            commit == nil || !exists ? [] : [item("Mostra le modifiche", "plus.forwardslash.minus", .showChange, value: file.path),
                                             item("Mostra il file intero in questo commit", "doc.text", .showWholeFile, value: file.path),
                                             item("Confronta con il file attuale", "arrow.left.arrow.right", .compareWithCurrent, value: file.path)],
            commit == nil || !exists || isComparison ? [] : [item("Ripristina il file a questo commit…", "arrow.counterclockwise", .restoreFile, commit: commit, value: file.path, isDestructive: true)],
            review.map { [$0 ? item("Segna come da rivedere", "circle", .markNotReviewed, commit: commit, value: file.path) : item("Segna come rivisto", "checkmark.circle", .markReviewed, commit: commit, value: file.path)] } ?? [],
            (absolutePath.map { [item("Copia percorso", "doc.on.doc", .copy, value: Paths.native($0))] } ?? []) + [item("Copia percorso relativo", "doc.on.doc", .copy, value: file.path)],
        ])
    }

    static func symbol(_ kind: GitReference.Kind) -> String {
        switch kind {
        case .branch: "arrow.triangle.branch"
        case .remoteBranch: "cloud"
        case .tag: "tag"
        case .stash: "tray"
        }
    }
}

extension GitStatus.Operation {
    var label: String {
        switch self {
        case .merge: "Merge"
        case .rebase: "Rebase"
        case .cherryPick: "Cherry-pick"
        case .revert: "Revert"
        case .bisect: "Bisect"
        }
    }
    /// The command that started it.
    var command: String {
        switch self {
        case .merge: "merge"
        case .rebase: "rebase"
        case .cherryPick: "cherry-pick"
        case .revert: "revert"
        case .bisect: "bisect"
        }
    }
}
