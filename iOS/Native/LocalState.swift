import Foundation

/// A view of a Mac.
struct Place: Codable, Hashable {
    /// `KnownMac.id`.
    let mac: String
    let view: RemoteView
}

/// What the phone keeps when the app is closed: no content of the Macs but the drafts of the user.
/// The file is closed while the phone is locked and never goes into a backup.
@MainActor
final class LocalState {
    private struct Saved: Codable {
        var view: Place?
        var expanded: Set<String> = []
        /// By Mac and chat.
        var drafts: [String: String] = [:]
        var mutedMacs: Set<String> = []
    }

    private var saved = Saved()
    /// Nothing was ever saved: the app is new, or comes from version 1.
    private(set) var isNew = true
    private var saving: Task<Void, Never>?
    private let file = URL.applicationSupportDirectory.appendingPathComponent("state.json")

    init() {
        if let data = try? Data(contentsOf: file), let known = try? JSONDecoder().decode(Saved.self, from: data) { (saved, isNew) = (known, false) }
    }

    var view: Place? { get { saved.view } set { if newValue != saved.view { saved.view = newValue; changed() } } }
    var expanded: Set<String> { get { saved.expanded } set { saved.expanded = newValue; changed() } }
    var mutedMacs: Set<String> { get { saved.mutedMacs } set { saved.mutedMacs = newValue; changed() } }

    func draft(mac: String, chat: String) -> String { saved.drafts[mac + "|" + chat] ?? "" }
    func setDraft(_ text: String, mac: String, chat: String) {
        let key = mac + "|" + chat, new = text.isEmpty ? nil : text
        guard saved.drafts[key] != new else { return }
        saved.drafts[key] = new
        changed()
    }

    func forget(mac: String) {
        if saved.view?.mac == mac { saved.view = nil }
        saved.expanded = saved.expanded.filter { $0 != mac && !$0.hasPrefix(mac + "|") }
        saved.drafts = saved.drafts.filter { !$0.key.hasPrefix(mac + "|") }
        saved.mutedMacs.remove(mac)
        saveNow()
    }

    /// Typing changes it many times a second.
    private func changed() {
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Also before the app goes to the background, where it may be closed without a word.
    func saveNow() {
        saving?.cancel()
        saving = nil
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
        var place = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
    }
}
