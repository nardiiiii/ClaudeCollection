import Foundation

/// The lists of one Mac: projects, folders, favourites, open chats and limits.
struct RemoteOverview: Equatable, Sendable {
    struct Project: Equatable, Sendable, Identifiable {
        let id: String, name: String, path: String, location: String
        let isContainer: Bool, isFavorite: Bool
        /// A base folder, and one that cannot be moved because it is a base folder or holds one.
        let isRoot: Bool, isFixed: Bool
        let chats: Int, inside: Int
        let date: Date?
        let activity: RemoteActivity?

        func matches(_ search: String) -> Bool {
            search.isEmpty || name.localizedCaseInsensitiveContains(search) || location.localizedCaseInsensitiveContains(search)
        }
    }
    struct Row: Equatable, Sendable {
        let key: String, name: String
        let depth: Int
        /// Nil for a folder that is among the favourites: here it only holds its content.
        let project: String?
    }
    struct OpenChat: Equatable, Sendable, Identifiable {
        let id: String, project: String, title: String
        let activity: RemoteActivity?
        let attention: Attention?
    }
    struct Attention: Equatable, Sendable {
        enum Kind: String, Sendable { case needsAnswer, finished, failed }
        let id: String
        let kind: Kind
        let date: Date
    }

    let projects: [String: Project]
    let rows: [Row]
    let favorites: [String]
    let openChats: [OpenChat]
    let limits: RemoteLimits?
    let version: String?

    init(_ o: JSONObject) {
        var all: [String: Project] = [:]
        for case let (id, p as JSONObject) in o.object("projects") ?? [:] {
            all[id] = Project(id: id, name: p.text("name") ?? "", path: p.text("path") ?? "", location: p.text("location") ?? "", isContainer: p.flag("isContainer"),
                              isFavorite: p.flag("isFavorite"), isRoot: p.flag("isRoot"), isFixed: p.flag("isFixed"), chats: p.whole("chats") ?? 0, inside: p.whole("inside") ?? 0, date: p.date("date"),
                              activity: p.text("activity").flatMap(RemoteActivity.init))
        }
        projects = all
        rows = o.list("rows").map { Row(key: $0.text("key") ?? "", name: $0.text("name") ?? "", depth: $0.whole("depth") ?? 0, project: $0.text("project")) }
        favorites = o.texts("favorites").filter { all[$0] != nil }
        openChats = o.list("openChats").map { c in
            OpenChat(id: c.text("id") ?? "", project: c.text("project") ?? "", title: c.text("title") ?? "", activity: c.text("activity").flatMap(RemoteActivity.init),
                     attention: c.object("attention").flatMap { a in
                         a.text("kind").flatMap(Attention.Kind.init).map { Attention(id: a.text("id") ?? "", kind: $0, date: a.date("date") ?? .now) }
                     })
        }
        limits = o.object("limits").map(RemoteLimits.init)
        version = o.text("version")
    }

    /// Waiting for an answer wins over working.
    var activity: RemoteActivity? {
        openChats.contains { $0.activity == .waiting } ? .waiting : openChats.contains { $0.activity == .working } ? .working : nil
    }

    /// The rows not inside a closed one: the same as `SidebarNode.visible`, which works on the tree before it becomes rows.
    static func visible(_ rows: [Row], isOpen: (Row) -> Bool) -> [Row] {
        var shown: [Row] = [], closed = Int.max
        for row in rows where row.depth <= closed {
            shown.append(row)
            closed = isOpen(row) ? .max : row.depth
        }
        return shown
    }
}

/// The limits of the subscription, with the words already chosen by the Mac.
struct RemoteLimits: Equatable, Sendable {
    struct Window: Equatable, Sendable, Identifiable {
        struct Tick: Equatable, Sendable { let from: Double, to: Double, label: String, isNow: Bool }
        let name: String, status: String, words: String, spoken: String
        let used: Double?, even: Double?, projected: Double?
        let percent: String?, state: String?, burst: String?, one: String?, two: String?, pace: String?, reset: String?, age: String?, bar: String?
        let isOld: Bool, isDry: Bool
        let ticks: [Tick]
        var id: String { name }
    }
    struct Chart: Equatable, Sendable {
        struct Point: Equatable, Sendable { let date: Date, value: Double }
        struct Day: Equatable, Sendable { let from: Date, to: Date, label: String }
        let start: Date, end: Date, now: Date
        let runsOut: Date?
        let used: Double
        let state: String
        let isOld: Bool, hasBreaks: Bool, isAhead: Bool
        let spans: [[Date]]
        let even: [Point], usedLine: [Point], projection: [Point], burst: [Point]
        let days: [Day]
        let evenName: String?, projectionName: String?, withoutName: String?
    }

    let isUpdating: Bool, isAvailable: Bool
    /// The place in `windows` of the one to worry about.
    let critical: Int?
    let age: String
    let windows: [Window]
    let chart: Chart?

    init(_ o: JSONObject) {
        func date(_ value: Any) -> Date? { (value as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } }
        isUpdating = o.flag("isUpdating")
        isAvailable = o.flag("isAvailable")
        critical = o.whole("critical")
        age = o.text("age") ?? ""
        windows = o.list("windows").map { w in
            Window(name: w.text("name") ?? "", status: w.text("status") ?? "", words: w.text("words") ?? "", spoken: w.text("spoken") ?? "", used: w.number("used"),
                   even: w.number("even"), projected: w.number("projected"), percent: w.text("percent"), state: w.text("state"),
                   burst: w.text("burst"), one: w.text("one"), two: w.text("two"), pace: w.text("pace"), reset: w.text("reset"), age: w.text("age"), bar: w.text("bar"),
                   isOld: w.flag("isOld"), isDry: w.flag("isDry"),
                   ticks: w.list("ticks").map { Window.Tick(from: $0.number("from") ?? 0, to: $0.number("to") ?? 0, label: $0.text("label") ?? "", isNow: $0.flag("isNow")) })
        }
        chart = o.object("chart").flatMap { c in
            func points(_ key: String) -> [Chart.Point] {
                (c[key] as? [[Any]] ?? []).compactMap { p in p.count == 2 ? date(p[0]).flatMap { d in (p[1] as? Double).map { Chart.Point(date: d, value: $0) } } : nil }
            }
            guard let start = c.date("start"), let end = c.date("end"), let now = c.date("now") else { return nil }
            let names = c.object("names") ?? [:]
            return Chart(start: start, end: end, now: now, runsOut: c.date("runsOut"), used: c.number("used") ?? 0, state: c.text("state") ?? "", isOld: c.flag("isOld"),
                         hasBreaks: c.flag("hasBreaks"), isAhead: c.flag("isAhead"), spans: (c["spans"] as? [[Any]] ?? []).map { $0.compactMap(date) }.filter { $0.count == 2 },
                         even: points("even"), usedLine: points("usedLine"), projection: points("projection"), burst: points("burst"),
                         days: c.list("days").map { Chart.Day(from: $0.date("from") ?? start, to: $0.date("to") ?? end, label: $0.text("label") ?? "") },
                         evenName: names.text("even"), projectionName: names.text("projection"), withoutName: names.text("without"))
        }
    }
}
