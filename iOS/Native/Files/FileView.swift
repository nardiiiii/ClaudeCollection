import SwiftUI
import UIKit

/// A file of a project on a Mac: text by lines, Markdown as a document, pictures to zoom.
struct FileView: View {
    let session: MacSession
    let project: String
    let path: String
    /// The file on screen, kept while the Mac reads it again: it must not empty.
    @State private var file: RemoteFile?
    @State private var actions: FileActions
    @State private var position = ScrollPosition(idType: RemoteFile.Line.ID.self)
    @State private var isAtBottom = true
    /// Coloured lines, by line, and the parts they were made from.
    @State private var colors: [RemoteFile.Line.ID: AttributedString] = [:]
    @State private var coloredParts: [RemoteFile.Part] = []
    @State private var image: UIImage?
    @State private var pictureFailed = false
    @State private var showsFull = false
    @ScaledMetric(relativeTo: .caption) private var numberWidth: CGFloat = 36
    @Environment(AppModel.self) private var model

    /// Longer texts stay plain, as in the Mac.
    private static let maxColoured = 100_000
    /// The part after the last is asked for when this row from the end appears.
    private static let ahead = 40

    init(session: MacSession, project: String, path: String) {
        (self.session, self.project, self.path) = (session, project, path)
        _actions = State(initialValue: FileActions(session: session, project: project))
    }

    /// The file the Mac is reading now, if it is this one.
    private var current: RemoteFile? {
        guard let file = session.file, file.project == project, file.path == path else { return nil }
        return file
    }

    private var name: String { RemoteEntry(path: path).name }
    private var subtitle: String {
        let folder = RemoteEntry.folder(of: path)
        return folder.isEmpty ? (session.overview?.projects[project]?.name ?? "") : folder
    }

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { notices }
            .navigationTitle(name)
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Azioni", systemImage: "ellipsis") {
                        Button("Aggiorna", systemImage: "arrow.clockwise") { file?.reread() }
                        if file?.hasMore == true {
                            Button("Vai alla fine", systemImage: "arrow.down.to.line") { Task { await toEnd() } }
                        }
                        if session.canWrite || session.canDownload, let file, !file.isMissing {
                            Divider()
                            FileMenu(entry: file.entry, actions: actions)
                        }
                    }
                }
            }
            .fileActions(actions)
            .onAppear(perform: linkActions)
            .onChange(of: current.map { ObjectIdentifier($0) }, initial: true) { _, _ in
                if let current { file = current }
            }
            .onChange(of: file?.parts, initial: true) { _, parts in colour(parts ?? []) }
    }

    @ViewBuilder private var content: some View {
        if let file {
            switch file.content {
            case .loading: loading
            case .message(let text):
                ContentUnavailableView {
                    Label(name, systemImage: "doc")
                } description: {
                    Text(text)
                } actions: {
                    if session.canDownload, !file.isMissing {
                        ShareButtons(entry: file.entry, session: session, project: project).buttonStyle(.bordered)
                    }
                }
            case .markdown(let text): markdown(text)
            case .picture: picture
            case .text: lines(file)
            }
        } else {
            loading
        }
    }

    @ViewBuilder private var loading: some View {
        if let reason = session.goneReason {
            ContentUnavailableView {
                Label("Contenuto non disponibile", systemImage: "exclamationmark.triangle")
            } description: {
                Text(reason)
            } actions: {
                Button("Riprova") { session.reload() }.buttonStyle(.bordered)
            }
        } else {
            ProgressView("Lettura del file…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Above the content, under the link: the file is gone, or the last reading failed.
    private var notices: some View {
        VStack(spacing: 0) {
            LinkBar(session: session)
            if let file, file.isMissing, !isMessage(file.content) {
                notice("Il file è stato eliminato o spostato. Qui vedi l'ultima versione letta.")
            }
            if let problem = file?.problem { notice(problem) }
        }
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
    }

    private func isMessage(_ content: RemoteFile.Content) -> Bool {
        if case .message = content { true } else { false }
    }

    private func markdown(_ text: String) -> some View {
        ScrollView {
            MarkdownText(source: text).equatable()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .environment(\.macSession, session)
        .environment(\.projectID, project)
        .environment(\.openURL, OpenURLAction { url in
            // As in the chats: nothing but pages and mail may leave the app.
            ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
    }

    private var picture: some View {
        ScrollView {
            if let image {
                Button { showsFull = true } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityHint("Apre l'immagine a schermo intero")
                .padding(16)
            } else if pictureFailed {
                Label("Immagine non disponibile", systemImage: "photo")
                    .foregroundStyle(.secondary)
                    .padding(16)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .task(id: file?.version) { await loadPicture() }
        .fullScreenCover(isPresented: $showsFull) {
            if let image { PictureViewer(image: image, label: name) }
        }
    }

    /// The old picture stays until the new one is ready.
    private func loadPicture() async {
        guard let data = await session.picture(path, project: project),
              let decoded = await UIImage(data: data)?.byPreparingForDisplay() else {
            image = nil
            pictureFailed = true
            return
        }
        image = decoded
        pictureFailed = false
    }

    private func lines(_ file: RemoteFile) -> some View {
        let trigger = lastTrigger(file)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if file.startsLater {
                    Button("Torna all'inizio") { Task { await toStart() } }
                        .buttonStyle(.bordered)
                        .padding(16)
                }
                ForEach(file.parts) { part in
                    ForEach(part.lines) { line in row(line, of: file, trigger: trigger) }
                }
                if file.isLoadingMore {
                    ProgressView().frame(maxWidth: .infinity).padding(16)
                } else if file.hasMore {
                    Button("Mostra altro") { Task { await file.showMore() } }
                        .buttonStyle(.bordered)
                        .padding(16)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY < 40 } action: { isAtBottom = $1 }
        // A log is followed while it grows, if its end is on screen.
        .onChange(of: file.parts) { _, _ in
            if file.isAtEnd, isAtBottom { position.scrollTo(edge: .bottom) }
        }
    }

    private func row(_ line: RemoteFile.Line, of file: RemoteFile, trigger: RemoteFile.Line.ID?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(line.number.map { String($0) } ?? "")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(minWidth: numberWidth, alignment: .trailing)
                .accessibilityHidden(true)
            Text(line.text.isEmpty ? AttributedString(" ") : (colors[line.id] ?? AttributedString(line.text)))
                .font(.system(.footnote, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12) // not around them all, or going to a row would also move sideways
        .onAppear {
            if line.id == trigger { Task { await file.showMore() } }
        }
    }

    /// The row that asks for the next part: the last but forty, or the last one if there are fewer.
    private func lastTrigger(_ file: RemoteFile) -> RemoteFile.Line.ID? {
        guard let lines = file.parts.last?.lines, !lines.isEmpty else { return nil }
        return lines[lines.count > Self.ahead ? lines.count - Self.ahead : lines.count - 1].id
    }

    /// Colours the parts that are new or changed, off the main actor, and forgets the parts that are gone.
    private func colour(_ parts: [RemoteFile.Part]) {
        guard let language = CodeLanguage(path: path) else { return }
        coloredParts = coloredParts.filter { parts.contains($0) }
        colors = colors.filter { key, _ in coloredParts.contains { $0.id == key.part } }
        for part in parts where !coloredParts.contains(part) && part.lines.reduce(0, { $0 + $1.text.count }) <= Self.maxColoured {
            coloredParts.append(part)
            colors = colors.filter { key, _ in key.part != part.id }
            Task {
                let coloured = await Task.detached(priority: .userInitiated) { Self.colours(of: part, language: language) }.value
                // A part that has gone or changed meanwhile is not shown.
                guard coloredParts.contains(part) else { return }
                colors.merge(coloured) { _, new in new }
            }
        }
    }

    /// The colours of each row. Rows of one long line are coloured together, then cut back into their rows.
    nonisolated private static func colours(of part: RemoteFile.Part, language: CodeLanguage) -> [RemoteFile.Line.ID: AttributedString] {
        var code = ""
        for (i, line) in part.lines.enumerated() {
            if i > 0, line.number != nil { code += "\n" }
            code += line.text
        }
        let coloured = Highlighter.lines(code, language: language)
        var result: [RemoteFile.Line.ID: AttributedString] = [:]
        var logical = -1, offset = 0
        for line in part.lines {
            if logical < 0 || line.number != nil {
                logical += 1
                offset = 0
            }
            guard logical < coloured.count else { break }
            let whole = coloured[logical]
            let total = whole.characters.count
            let from = whole.characters.index(whole.startIndex, offsetBy: min(offset, total))
            let to = whole.characters.index(whole.startIndex, offsetBy: min(offset + line.text.count, total))
            result[line.id] = AttributedString(whole[from..<to])
            offset += line.text.count
        }
        return result
    }

    /// The actions on the file change this page: it goes, is renamed or moved, or a copy is opened.
    private func linkActions() {
        let macID = session.id, projectID = project, filePath = path, app = model
        actions.onDone = { kind, new in
            let here = Place(mac: macID, view: .file(project: projectID, path: filePath))
            switch kind {
            case .create: break
            case .trash:
                if let i = app.path.lastIndex(of: here) { app.path.remove(at: i) }
            case .rename, .move:
                guard let new, let i = app.path.lastIndex(of: here) else { return }
                app.path[i] = Place(mac: macID, view: .file(project: projectID, path: new))
            case .duplicate:
                if let new { app.path.append(Place(mac: macID, view: .file(project: projectID, path: new))) }
            }
        }
    }

    private func toStart() async {
        guard let file else { return }
        await file.toStart()
        position.scrollTo(edge: .top)
    }

    private func toEnd() async {
        guard let file else { return }
        await file.toEnd()
        position.scrollTo(edge: .bottom)
    }
}
