import SwiftUI

/// Over the message box, outside the conversation: nothing Claude writes can look like it or take its place.
struct RequestBar: View {
    let request: RemoteRequest
    let others: Int
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Claude aspetta una tua risposta").fontWeight(.medium)
                    Text(others > 0 ? "\(request.heading), e altre \(others)" : request.heading).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.orange, lineWidth: 1.5))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Mostra la richiesta e i pulsanti per rispondere")
    }
}

extension RemoteRequest {
    /// In the words of the Mac.
    var heading: String {
        switch kind {
        case .permission: "Claude chiede il permesso: \(title.lowercased())"
        case .plan: "Piano proposto da Claude"
        case .question: questions.count == 1 ? questions[0].text : "\(questions.count) domande di Claude"
        case nil: title
        }
    }
}

/// The requests of a chat, one at a time, with the whole of what is asked. It closes when none is left.
struct RequestSheet: View {
    let session: MacSession
    let place: RemoteView
    let chatTitle: String
    let requests: [RemoteRequest]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let request = requests.first {
                RequestView(session: session, place: place, chatTitle: chatTitle, request: request).id(request.id)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            }
        }
        .onChange(of: requests.isEmpty, initial: true) { if requests.isEmpty { dismiss() } }
    }
}

private struct RequestView: View {
    let session: MacSession
    let place: RemoteView
    let chatTitle: String
    let request: RemoteRequest
    @Environment(\.dynamicTypeSize) private var textSize
    /// A new request takes the place of the one just answered: a second tap meant for that one must not answer it.
    @State private var isFresh = true
    /// Answered: it goes as soon as the Mac says so.
    @State private var isDone = false
    @State private var problem: String?
    @State private var chosen: [String: Set<String>] = [:]
    @State private var other: [String: String] = [:]

    private var project: String { session.overview?.projects[place.project]?.name ?? "" }
    private var isOff: Bool { isFresh || isDone || session.isAnswering(request.id) || !session.isLinked }
    /// The user must see the whole change before approving it.
    private var waitsForDiff: Bool { request.kind == .permission && request.isDiffPending }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text([session.name, project, chatTitle].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                if request.kind != .question { Label(request.heading, systemImage: request.symbol).font(.headline) }
                content
                if textSize.isAccessibilitySize { answer } // beside the content they would leave it no room
            }
            .padding(16)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !textSize.isAccessibilitySize {
                answer.padding(16).frame(maxWidth: 700).frame(maxWidth: .infinity).background(.bar)
            }
        }
        .navigationTitle("Claude aspetta")
        .navigationSubtitle(session.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            isFresh = false
        }
    }

    // MARK: What is asked

    @ViewBuilder private var content: some View {
        switch request.kind {
        case .plan: MarkdownText(source: request.plan).equatable()
        case .question: ForEach(request.questions.indices, id: \.self) { question(request.questions[$0]) }
        case .permission, nil:
            if request.isDiffPending {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Preparo le differenze…").foregroundStyle(.secondary)
                }
            } else if let diff = request.diff { DiffView(diff: diff, limit: 400).equatable() } else if !request.details.isEmpty { whole(request.details) }
            if let similar = request.similar, similar.kind == "rules" {
                Text("“Approva simili” vale solo in questa chat, per:").font(.callout).foregroundStyle(.secondary)
                whole(similar.description)
            }
        }
    }

    /// Nothing of what is approved stays out of sight. Plain: a very long text is cut by the other views.
    private func whole(_ text: String) -> some View {
        Text(text)
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func question(_ q: RemoteRequest.Question) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(q.text).font(.headline)
            ForEach(q.options, id: \.label) { option in
                row(option, of: q)
                if !option.preview.isEmpty, chosen[q.text]?.contains(option.label) ?? false { DetailText(text: option.preview) }
            }
            TextField("Altra risposta", text: Binding { other[q.text] ?? "" } set: { new in
                other[q.text] = new
                if !q.allowsSeveral, !new.isEmpty { chosen[q.text] = [] }
            }, axis: .vertical)
            .textFieldStyle(.roundedBorder)
        }
        .disabled(!session.canWrite || isDone)
    }

    private func row(_ option: RemoteRequest.Option, of q: RemoteRequest.Question) -> some View {
        let isOn = chosen[q.text]?.contains(option.label) ?? false
        return Button {
            if q.allowsSeveral { chosen[q.text, default: []].formSymmetricDifference([option.label]) } else {
                chosen[q.text] = [option.label]
                other[q.text] = ""
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: q.allowsSeveral ? (isOn ? "checkmark.square.fill" : "square") : (isOn ? "largecircle.fill.circle" : "circle"))
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label)
                    if !option.description.isEmpty { Text(option.description).font(.callout).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func reply(to q: RemoteRequest.Question) -> String {
        let free = (other[q.text] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (q.options.map(\.label).filter { chosen[q.text]?.contains($0) ?? false } + (free.isEmpty ? [] : [free])).joined(separator: ", ")
    }

    // MARK: Answer

    @ViewBuilder private var answer: some View {
        VStack(spacing: 10) {
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading) }
            if !session.isLinked {
                note("\(session.name) non è collegato: potrai rispondere quando torna disponibile.")
            } else if session.isReadOnly {
                note("Questo iPhone può solo leggere: rispondi sul Mac.")
            } else {
                switch request.kind {
                case .permission:
                    main("Approva", "allow").disabled(waitsForDiff)
                    if let similar = request.similar {
                        side(similar.kind == "acceptEdits" ? "Approva e accetta le modifiche ai file in questa chat" : "Approva simili in questa chat", "allowSimilar")
                            .disabled(waitsForDiff)
                    }
                    side("Rifiuta", "deny", role: .destructive)
                case .plan:
                    main("Approva", "allow")
                    side("Continua a pianificare", "deny")
                case .question:
                    main("Invia risposta", "answer").disabled(request.questions.contains { reply(to: $0).isEmpty })
                    side("Non rispondere", "deny")
                case nil: note("Questa richiesta è di una versione più recente: rispondi sul Mac o aggiorna l'app.")
                }
            }
        }
        .disabled(isOff)
    }

    private func note(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }

    private func main(_ title: String, _ decision: String) -> some View {
        Button { decide(decision) } label: {
            Group { if session.isAnswering(request.id) || isDone { ProgressView() } else { Text(title) } }.frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private func side(_ title: String, _ decision: String, role: ButtonRole? = nil) -> some View {
        Button(role: role) { decide(decision) } label: { Text(title).frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large)
    }

    private func decide(_ decision: String) {
        guard case .chat(let project, let chat) = place, !isOff else { return }
        var params: JSONObject = ["project": project, "chat": chat, "request": request.id, "decision": decision]
        if decision == "answer" { params["answers"] = Dictionary(request.questions.map { ($0.text, reply(to: $0)) }) { $1 } }
        problem = nil
        Task {
            let outcome = await session.act("chat.answer", params)
            if case .done = outcome { isDone = true } else { problem = outcome.problem }
        }
    }
}
