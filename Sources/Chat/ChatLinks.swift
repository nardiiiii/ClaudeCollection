import SwiftUI
import UniformTypeIdentifiers

/// Links in Claude's answers. Those to files are paths, often relative to the project, that the system cannot open by itself.
enum ChatLinks {
    enum Target: Equatable {
        case web
        case file(URL)
        case missing(String)
    }

    static func target(of url: URL, project: String) -> Target {
        let text = url.absoluteString
        // "App.swift:42" is read as a URL whose scheme is "App.swift".
        let isPathWithLine = text.wholeMatch(of: #/[^:\/]+(:\d+){1,2}(\#.*)?/#) != nil
        if url.scheme != nil, !url.isFileURL, !isPathWithLine { return .web }

        let raw = url.isFileURL ? url.path : String(text.prefix { $0 != "#" && $0 != "?" })
        let path = url.isFileURL ? raw : raw.removingPercentEncoding ?? raw
        // The line is dropped only if no file has that exact name.
        for candidate in [path, path.replacing(#/(:\d+(-\d+)?){1,2}$/#, with: "")] {
            let expanded = (candidate as NSString).expandingTildeInPath
            let file = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded)
                : URL(fileURLWithPath: project, isDirectory: true).appendingPathComponent(expanded)
            if FileManager.default.fileExists(atPath: file.path) { return .file(file.standardizedFileURL) }
        }
        return .missing(path)
    }

    /// Only documents: opening an app or a script would run it, and the link may come from text Claude has read.
    static func isSafeToOpen(_ file: URL) -> Bool {
        guard let values = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey, .isExecutableKey]),
              values.isRegularFile == true, values.isExecutable != true, let type = values.contentType else { return false }
        return [UTType.text, .image, .pdf, .audiovisualContent].contains { type.conforms(to: $0) }
    }

    @MainActor static func open(_ url: URL, project: String) -> OpenURLAction.Result {
        switch target(of: url, project: project) {
        case .web:
            return .systemAction
        case .file(let file):
            if isSafeToOpen(file) { FileOps.open([file]) } else { Store.reveal(file.path) }
        case .missing(let path):
            let alert = NSAlert()
            alert.messageText = "File non trovato"
            alert.informativeText = "\(path)\n\nPotrebbe essere stato spostato, rinominato o eliminato."
            alert.runModal()
        }
        return .handled
    }
}
