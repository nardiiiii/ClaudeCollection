import Foundation
import Observation

/// A conversation as a Mac shows it: a chat, or what one of its agents does. Applying the news in order gives what a new snapshot would.
@MainActor
@Observable
final class RemoteChat {
    private(set) var fields = RemoteChatFields([:])
    private(set) var items: [RemoteItem] = []
    /// False until the first snapshot.
    private(set) var isLoaded = false
    /// What Clawd acts out. Only clawd.js reads it.
    private(set) var clawd: JSONObject = [:]
    /// Everything received, by name: a change brings only the fields that are different.
    @ObservationIgnored private var received: JSONObject = [:]
    /// Where each item is: a long conversation would be searched at every word.
    @ObservationIgnored private var places: [String: Int] = [:]

    func apply(_ event: LiveEvent) {
        switch event.name {
        case "chat.snapshot":
            received = event.data.object("fields") ?? [:]
            items = event.items
            index()
            read()
            isLoaded = true
        case "chat.changed":
            received.merge(event.data.object("fields") ?? [:]) { $1 }
            read()
        case "chat.text":
            guard let id = event.data.text("id"), let i = places[id] else { return }
            items[i].append(event.data.text("text") ?? "")
        case "chat.items": change(event)
        default: break
        }
    }

    private func change(_ event: LiveEvent) {
        var new = items, hasMoved = false
        for item in event.items {
            if let i = places[item.id] { new[i] = item } else {
                places[item.id] = new.count
                new.append(item)
            }
        }
        let removed = Set(event.data.texts("removed"))
        if !removed.isEmpty { new.removeAll { removed.contains($0.id) }; hasMoved = true }
        if let order = event.data["order"] as? [String] {
            let known = Dictionary(new.map { ($0.id, $0) }) { $1 }
            new = order.compactMap { known[$0] }
            hasMoved = true
        }
        items = new
        if hasMoved { index() }
    }

    private func index() { places = Dictionary(items.enumerated().map { ($1.id, $0) }) { $1 } }

    private func read() {
        let new = RemoteChatFields(received)
        if new != fields { fields = new }
        let doing = received.object("clawd") ?? [:]
        if !(doing as NSDictionary).isEqual(to: clawd) { clawd = doing }
    }
}

/// What a command in the background writes.
@MainActor
@Observable
final class RemoteShell {
    private(set) var title = ""
    private(set) var command = ""
    private(set) var status = ""
    private(set) var outcome = RemoteTool.Outcome.running
    private(set) var canStop = false
    private(set) var text = ""
    /// Where `text` begins in the file: what comes before can be asked for.
    private(set) var start = 0
    private(set) var isMissing = false
    private(set) var isLoaded = false

    func apply(_ event: LiveEvent) {
        guard event.name == "shell.output" else { return }
        let o = event.data
        title = o.text("title") ?? title
        command = o.text("command") ?? command
        status = o.text("status") ?? status
        outcome = o.text("outcome").flatMap(RemoteTool.Outcome.init) ?? outcome
        canStop = o.flag("canStop")
        isLoaded = true
        guard let new = o.text("text") else { return }
        isMissing = o.flag("isMissing")
        if o.flag("isAppend") { text += new } else { (text, start) = (new, o.whole("start") ?? 0) }
    }

    func prepend(_ older: String, from place: Int) { (text, start) = (older + text, place) }
}
