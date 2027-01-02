import Foundation
import Observation

/// A file or a folder of a project. Paths are relative to the project, "" is the project itself.
struct RemoteEntry: Identifiable, Equatable, Sendable {
    let path: String, name: String
    let isDirectory: Bool
    let size: Int?
    let date: Date?
    /// The Mac refuses to rename, move or throw away a file that is no longer the one seen here.
    let version: String?
    var id: String { path }
    var folder: String { Self.folder(of: path) }

    init(path: String, isDirectory: Bool = false, version: String? = nil) {
        (self.path, self.isDirectory, self.version) = (path, isDirectory, version)
        name = path.split(separator: "/").last.map(String.init) ?? path
        (size, date) = (nil, nil)
    }

    init(_ o: JSONObject) {
        path = o.text("path") ?? ""
        name = o.text("name") ?? ""
        isDirectory = o.flag("isDirectory")
        size = o.whole("size")
        date = o.date("date")
        version = o.text("version")
    }

    static func folder(of path: String) -> String { path.lastIndex(of: "/").map { String(path[..<$0]) } ?? "" }
}

/// The files of one project as a tree: the folders read so far, the open ones and the search.
/// It outlives its view, so that coming back finds the same folders open.
@MainActor
@Observable
final class RemoteFolders {
    struct Row: Identifiable, Equatable {
        let entry: RemoteEntry
        let depth: Int
        let isOpen: Bool
        var id: String { entry.path }
    }

    let project: String
    private(set) var folders: [String: [RemoteEntry]] = [:]
    private(set) var open: Set<String> = []
    /// Why the project could not be read, if nothing of it is on screen.
    private(set) var problem: String?
    var search = "" { didSet { if search != oldValue { searchChanged() } } }
    /// Nil until the first answer to this search.
    private(set) var results: [RemoteEntry]?
    private(set) var searchProblem: String?
    /// The result of a search to bring on screen in the tree.
    private(set) var revealed: String?

    private struct News { var folders: Set<String> = [], isAll = false, hasNames = false }

    private unowned let session: MacSession
    @ObservationIgnored private var news: News?
    @ObservationIgnored private var draining: Task<Void, Never>?
    @ObservationIgnored private var searching: Task<Void, Never>?

    init(session: MacSession, project: String) { (self.session, self.project) = (session, project) }

    var isLoaded: Bool { folders[""] != nil }
    var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var rows: [Row] {
        var rows: [Row] = []
        func add(_ folder: String, _ depth: Int) {
            for entry in folders[folder] ?? [] {
                let isOpen = entry.isDirectory && open.contains(entry.path)
                rows.append(Row(entry: entry, depth: depth, isOpen: isOpen))
                if isOpen { add(entry.path, depth + 1) }
            }
        }
        add("", 0)
        return rows
    }

    /// What is in a folder now, whether it is shown or not.
    func entries(_ folder: String) async throws -> [RemoteEntry] {
        let data = try await session.ask("/api/files", [("project", project), ("path", folder)])
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [JSONObject] else { throw LinkFailure.broken }
        return list.map(RemoteEntry.init)
    }

    func toggle(_ entry: RemoteEntry) {
        if open.remove(entry.path) != nil { return }
        open.insert(entry.path)
        if folders[entry.path] == nil { Task { await load(entry.path) } }
    }

    /// Opens the folders above a result of the search, and the result itself, then goes back to the tree.
    func reveal(_ entry: RemoteEntry) {
        let names = entry.path.split(separator: "/")
        let above = (1...max(names.count, 1)).map { names.prefix($0).joined(separator: "/") }
        open.formUnion(entry.isDirectory ? above : above.dropLast())
        search = ""
        Task {
            for folder in above where open.contains(folder) && folders[folder] == nil { await load(folder) }
            revealed = entry.path
        }
    }

    func forgetRevealed() { revealed = nil }

    private func load(_ folder: String) async {
        do {
            let list = try await entries(folder)
            folders[folder] = list
            if folder.isEmpty { problem = nil }
        } catch {
            if folder.isEmpty { if !isLoaded { problem = MacSession.words(for: error) } }
            else if MacSession.isGone(error) { forget(folder) }
            else if folders[folder] == nil { open.remove(folder) } // nothing to show inside: the user may open it again
        }
    }

    /// A folder that is no more goes with all it held.
    private func forget(_ folder: String) {
        folders = folders.filter { $0.key != folder && !$0.key.hasPrefix(folder + "/") }
        open = open.filter { $0 != folder && !$0.hasPrefix(folder + "/") }
    }

    // MARK: News

    /// One refresh at a time: what arrives meanwhile is put together and done after.
    func changed(_ folders: [String] = [], isAll: Bool = false, hasNames: Bool = true) {
        var all = news ?? News()
        all.folders.formUnion(folders)
        all.isAll = all.isAll || isAll
        all.hasNames = all.hasNames || hasNames
        news = all
        guard draining == nil else { return }
        draining = Task {
            while let next = news {
                news = nil
                await apply(next)
            }
            draining = nil
        }
    }

    private func apply(_ news: News) async {
        let known = Set(folders.keys)
        for folder in (news.isAll ? known.union(open).union([""]) : news.folders.intersection(known)).sorted() { await load(folder) }
        for folder in open {
            if let parent = folders[RemoteEntry.folder(of: folder)], !parent.contains(where: { $0.path == folder && $0.isDirectory }) { forget(folder) }
        }
        if news.isAll || news.hasNames, isSearching { find(after: 0) }
    }

    // MARK: Search

    private func searchChanged() {
        searching?.cancel()
        searchProblem = nil
        if isSearching { find(after: 0.3) } else { results = nil }
    }

    private func find(after delay: TimeInterval) {
        searching?.cancel()
        let text = search
        searching = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            do {
                let data = try await session.ask("/api/search", [("project", project), ("text", text)], silence: 30)
                guard !Task.isCancelled else { return }
                results = ((try? JSONSerialization.jsonObject(with: data)) as? [JSONObject] ?? []).map(RemoteEntry.init)
                searchProblem = nil
            } catch {
                guard !Task.isCancelled else { return }
                searchProblem = MacSession.words(for: error)
            }
        }
    }

    // MARK: Actions

    /// Does something to the files, then reads again the folders it touches, whatever the outcome: a refusal too may mean that they are old.
    func act(_ name: String, _ params: JSONObject, touching folders: [String]) async -> ActionOutcome {
        let outcome = await session.act(name, params.merging(["project": project]) { $1 })
        changed(folders)
        return outcome
    }
}

/// An open file, read in parts: as on the Mac when it is small, never more than twenty parts when it is long.
@MainActor
@Observable
final class RemoteFile {
    enum Content: Equatable { case loading, text, markdown(String), picture, message(String) }

    /// A piece of text on a row of its own. Very long lines are divided, or the screen would stop.
    struct Line: Identifiable, Equatable, Sendable {
        struct ID: Hashable, Sendable { let part: Int, index: Int }
        let id: ID
        /// Nil for what goes on from the row before.
        let number: Int?
        let text: String
    }

    struct Part: Identifiable, Equatable, Sendable {
        let start: Int
        let next: Int?
        let lines: [Line]
        var id: Int { start }

        init(text: String, firstLine: Int, continuesLine: Bool, start: Int, next: Int?) {
            (self.start, self.next) = (start, next)
            var rows = text.split(separator: "\n", omittingEmptySubsequences: false)
            if text.hasSuffix("\n") { rows.removeLast() } // the empty row after the last newline
            var lines: [Line] = []
            for (i, row) in rows.enumerated() {
                var rest = row, number = i == 0 && continuesLine ? nil : firstLine + i
                repeat {
                    lines.append(Line(id: Line.ID(part: start, index: lines.count), number: number, text: String(rest.prefix(Part.longest))))
                    rest = rest.dropFirst(Part.longest)
                    number = nil
                } while !rest.isEmpty
            }
            self.lines = lines
        }

        private static let longest = 2_000
    }

    private struct Answer: Sendable { let kind: String, text: String, version: String?, part: Part? }

    let project: String, path: String
    private(set) var content = Content.loading
    private(set) var parts: [Part] = []
    private(set) var version: String?
    /// It is no more on the Mac: what is on screen is the last version read.
    private(set) var isMissing = false
    private(set) var problem: String?
    /// The end is on screen: it is followed while the file grows, as a log.
    private(set) var isAtEnd = false
    private(set) var isLoadingMore = false

    static let most = 20

    private unowned let session: MacSession
    /// An answer to a reading older than the last is thrown away.
    @ObservationIgnored private var reading = 0
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false

    init(session: MacSession, project: String, path: String) { (self.session, self.project, self.path) = (session, project, path) }

    /// For the actions on it.
    var entry: RemoteEntry { RemoteEntry(path: path, version: version) }
    var hasMore: Bool { parts.last?.next != nil }
    var startsLater: Bool { (parts.first?.start ?? 0) > 0 }

    // MARK: News

    func changed(version: String?) {
        guard let version else { isMissing = true; return }
        isMissing = false
        if version != self.version { reread() }
    }

    /// One reading at a time; a change that comes meanwhile asks for one more.
    func reread() {
        guard running == nil else { again = true; return }
        running = Task {
            repeat {
                again = false
                await attempt { self.isAtEnd ? try await self.readEnd() : try await self.read(count: max(1, self.parts.count), from: self.parts.first?.start ?? 0) }
            } while again
            running = nil
        }
    }

    // MARK: Moving

    func toStart() async { await attempt { try await self.read(count: 1, from: 0) } }
    func toEnd() async { await attempt { try await self.readEnd() } }

    func showMore() async {
        guard !isLoadingMore, running == nil, let next = parts.last?.next else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let mine = reading
        do {
            let answer = try await ask(String(next), version: version)
            guard mine == reading, let part = answer.part else { return }
            parts.append(part)
            if parts.count > Self.most { parts.removeFirst() }
            problem = nil
        } catch {
            guard mine == reading else { return }
            // Changed meanwhile: what comes next does not follow what is on screen.
            if Self.isOld(error) { reread() } else { failed(error) }
        }
    }

    private func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
            problem = nil
        } catch { failed(error) }
    }

    private func failed(_ error: Error) {
        if MacSession.isGone(error) {
            isMissing = true
            if content == .loading { content = .message("Il file non c'è più.") }
        } else { problem = MacSession.words(for: error) }
    }

    private static func isOld(_ error: Error) -> Bool { if case MacSession.QuestionFailure.status(409) = error { true } else { false } }

    // MARK: Reading

    private func ask(_ offset: String, version: String? = nil) async throws -> Answer {
        let values = [("project", project), ("path", path), ("offset", offset)] + (version.map { [("version", $0)] } ?? [])
        let data = try await session.ask("/api/file", values)
        return try await Task.detached {
            guard let o = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject, let kind = o.text("kind") else { throw LinkFailure.broken }
            let text = o.text("text") ?? ""
            return Answer(kind: kind, text: text, version: o.text("version"), part: kind != "text" ? nil
                : Part(text: text, firstLine: o.whole("firstLine") ?? 1, continuesLine: o.flag("continuesLine"), start: o.whole("start") ?? 0, next: o.whole("next")))
        }.value
    }

    private func read(count: Int, from start: Int, tries: Int = 0) async throws {
        reading += 1
        let mine = reading, first = try await ask(String(start))
        guard mine == reading else { return }
        guard let part = first.part else { return show(first) }
        if part.start == 0, part.next == nil, ["md", "markdown"].contains((path as NSString).pathExtension.lowercased()), !first.text.isEmpty { return show(first) }
        var read = [part]
        do {
            while let next = read.last?.next, read.count < min(count, Self.most) {
                let answer = try await ask(String(next), version: first.version)
                guard mine == reading else { return }
                guard let part = answer.part else { break }
                read.append(part)
            }
        } catch where Self.isOld(error) && tries < 3 { return try await self.read(count: count, from: start, tries: tries + 1) }
        guard mine == reading else { return }
        if start == 0, first.text.isEmpty { return show(first) }
        isAtEnd = false
        show(read, first.version)
    }

    private func readEnd() async throws {
        reading += 1
        let mine = reading, answer = try await ask("end")
        guard mine == reading else { return }
        guard let part = answer.part, !answer.text.isEmpty else { return show(answer) }
        isAtEnd = true
        show([part], answer.version)
    }

    private func show(_ parts: [Part], _ version: String?) {
        (self.version, isMissing) = (version, false)
        self.parts = parts
        content = .text
    }

    /// Something that is not lines of text.
    private func show(_ answer: Answer) {
        (version, isMissing, parts, isAtEnd) = (answer.version, false, [], false)
        content = switch answer.kind {
        case "picture": .picture
        case "text": answer.text.isEmpty ? .message("Il file è vuoto.") : .markdown(answer.text)
        default: .message(answer.text)
        }
    }
}
