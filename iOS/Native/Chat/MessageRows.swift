import SwiftUI
import UIKit

/// One item of a conversation on the iPhone, drawn as on the Mac. Equatable: the conversation skips the rows that did not change.
struct MessageRow: View, Equatable {
    let item: RemoteItem
    var isLatestChecklist = true
    /// A notice whose remedy still works.
    var isActionable = false
    @State private var showsSelection = false

    init(item: RemoteItem, isLatestChecklist: Bool = true, isActionable: Bool = false) {
        self.isActionable = isActionable
        self.item = item
        self.isLatestChecklist = isLatestChecklist
    }

    /// The state of the row is not compared: only what it is given.
    static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        lhs.item == rhs.item && lhs.isLatestChecklist == rhs.isLatestChecklist && lhs.isActionable == rhs.isActionable
    }

    var body: some View {
        switch item.content {
        case .user(let text, let files, let images, _):
            UserBubble(text: text, files: files, images: images)
                .contextMenu { actions(text) }
                .sheet(isPresented: $showsSelection) { SelectableTextSheet(text: text) }
        case .assistant(let text, let isStreaming):
            MarkdownText(source: text, isStreaming: isStreaming)
                .equatable()
                .frame(maxWidth: .infinity, alignment: .leading)
                .contextMenu { actions(text) }
                .sheet(isPresented: $showsSelection) { SelectableTextSheet(text: text) }
        case .thinking(let text):
            ThinkingRow(text: text)
        case .instructions(let text):
            VStack(alignment: .leading, spacing: 8) {
                Text("Istruzioni per l'agente")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                MarkdownText(source: text).equatable()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .notice(let notice):
            NoticeRow(notice: notice, isActionable: isActionable)
        case .tool(let tool):
            ToolRow(tool: tool, item: item.id, isLatestChecklist: isLatestChecklist)
        case .unknown(let title):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "questionmark.square.dashed")
                VStack(alignment: .leading, spacing: 2) {
                    if let title { Text(title).fontWeight(.medium) }
                    Text("Aggiorna l'app per vederlo.")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder private func actions(_ text: String) -> some View {
        Button("Copia", systemImage: "doc.on.doc") { Look.copy(text) }
        Button("Seleziona testo", systemImage: "selection.pin.in.out") { showsSelection = true }
        ShareLink(item: text) { Label("Condividi", systemImage: "square.and.arrow.up") }
    }
}

/// The message of the user: pictures and files above the bubble, as on the Mac.
private struct UserBubble: View {
    let text: String
    let files: [String]
    let images: [String]

    var body: some View {
        HStack {
            Spacer(minLength: 60)
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(images, id: \.self) { RemotePicture(path: $0, maxHeight: 160) }
                ForEach(files, id: \.self) { file in
                    Label(URL(fileURLWithPath: file).lastPathComponent, systemImage: "doc")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if !text.isEmpty {
                    Text(text)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityLabel("Tu: \(text)")
                }
            }
        }
    }
}

/// What Claude thought before answering: closed until asked for.
private struct ThinkingRow: View {
    let text: String
    @State private var isExpanded = false
    @ScaledMetric(relativeTo: .callout) private var symbolWidth: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.calm(.snappy(duration: 0.2))) { isExpanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "brain").frame(width: symbolWidth)
                    Text("Ragionamento").lineLimit(1).layoutPriority(1)
                    if !isExpanded {
                        Text(text.replacingOccurrences(of: "\n", with: " "))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Nasconde il ragionamento" : "Mostra il ragionamento")
            if isExpanded {
                MarkdownText(source: text).equatable()
                    .padding(.leading, symbolWidth + 8)
                    .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1).padding(.leading, 8) }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Notes of the conversation, shaped by kind as on the Mac, without buttons.
private struct NoticeRow: View {
    let notice: RemoteNotice
    let isActionable: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.macSession) private var session
    @Environment(\.chatPlace) private var place

    /// The Mac also offers what opens something on its screen: that is not for the phone.
    private var remedy: String? {
        guard isActionable, session?.canWrite == true, session?.features.contains("commands") == true else { return nil }
        return switch notice.action { case "retry": "Invia di nuovo"; case "reopen": "Riprendi"; default: nil }
    }

    @ViewBuilder private var remedyButton: some View {
        if let remedy, let session, let action = notice.action, case .chat(let project, let id)? = place {
            Button(remedy) { model.act("chat.perform", ["project": project, "chat": id, "action": action], on: session) }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .disabled(!session.isLinked || session.isActing("chat.perform", chat: id))
        }
    }

    var body: some View {
        switch notice.kind {
        case .interruption:
            Text(notice.text).font(.callout).foregroundStyle(.secondary)
        case .info:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle").accessibilityLabel("Informazione")
                if notice.text.count > 600 || notice.text.count(where: \.isNewline) > 8 {
                    DetailText(text: notice.text)
                } else {
                    Text(AnsiText.hasCodes(notice.text) ? AnsiText.attributed(notice.text) : AttributedString(notice.text))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        case .compaction:
            HStack(spacing: 10) {
                Rectangle().fill(.separator).frame(height: 1)
                Label(notice.text, systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Rectangle().fill(.separator).frame(height: 1)
            }
            .padding(.vertical, 4)
        case .error, .limit:
            let isError = notice.kind == .error
            let tint: Color = isError ? .red : .orange
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isError ? "xmark.octagon" : "exclamationmark.triangle")
                    .foregroundStyle(tint)
                    .accessibilityLabel(isError ? "Errore" : "Avviso")
                VStack(alignment: .leading, spacing: 8) {
                    Text(notice.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    remedyButton
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// A text to select part of, which the context menu cannot offer.
struct SelectableTextSheet: View {
    var title = "Seleziona testo"
    let text: String
    var isCode = false
    @Environment(\.dismiss) private var dismiss

    init(title: String = "Seleziona testo", text: String, isCode: Bool = false) {
        self.title = title
        self.text = text
        self.isCode = isCode
    }

    var body: some View {
        NavigationStack {
            SelectableText(text: text, isCode: isCode)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fine") { dismiss() }
                    }
                }
        }
    }
}

/// A read-only text view: the system selection works in it, and it follows the text size.
private struct SelectableText: UIViewRepresentable {
    let text: String
    let isCode: Bool

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.adjustsFontForContentSizeCategory = true
        view.font = isCode ? UIFontMetrics(forTextStyle: .callout).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular)) : .preferredFont(forTextStyle: .body)
        view.backgroundColor = .systemBackground
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}
