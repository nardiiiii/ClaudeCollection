import SwiftUI

/// A request from Claude. No button answers to Return, so typing can never approve an action by mistake.
struct RequestView: View {
    let request: PendingRequest
    let onDecision: (RequestDecision) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(.orange)
                Text("Claude aspetta una tua risposta").font(.callout).foregroundStyle(.secondary)
            }
            switch request.kind {
            case .permission: PermissionRequestView(request: request, onDecision: onDecision)
            case .question: QuestionRequestView(request: request, onDecision: onDecision)
            case .plan: PlanRequestView(request: request, onDecision: onDecision)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.orange, lineWidth: 1.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Claude aspetta una tua risposta")
    }
}

private struct PermissionRequestView: View {
    @Environment(\.projectPath) private var projectPath
    let request: PendingRequest
    let onDecision: (RequestDecision) -> Void

    var body: some View {
        let d = ToolDescription(name: request.toolName, input: request.input, project: projectPath)
        Label("Claude chiede il permesso: \(d.title.lowercased())", systemImage: d.symbol).font(.headline)
        if request.isDiffPending {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Preparo le differenze…").foregroundStyle(.secondary)
            }
        } else if let diff = request.diff {
            DiffView(diff: diff, limit: 400, maxHeight: 360).equatable()
        } else {
            DetailText(text: d.details, maxHeight: 200)
        }
        if case .rules(_, let description) = request.similar {
            Text("“Approva simili” vale solo in questa chat, per:")
                .font(.caption)
                .foregroundStyle(.secondary)
            DetailText(text: description, maxHeight: 120)
        }
        // On a narrow window the buttons go one above the other.
        ViewThatFits(in: .horizontal) {
            HStack {
                approveButton
                denyButton
                Spacer(minLength: 12)
                similarButton
            }
            VStack(alignment: .leading) {
                approveButton
                denyButton
                similarButton
            }
        }
    }

    @ViewBuilder private var approveButton: some View {
        Button("Approva") { onDecision(.allow) }
            .buttonStyle(.borderedProminent)
            .disabled(request.isDiffPending)
    }

    @ViewBuilder private var denyButton: some View {
        Button("Rifiuta") { onDecision(.deny("L'utente ha rifiutato questa azione.")) }
    }

    @ViewBuilder private var similarButton: some View {
        switch request.similar {
        case .rules: Button("Approva simili in questa chat") { onDecision(.allowSimilar) }.disabled(request.isDiffPending)
        case .acceptEdits: Button("Approva e accetta le modifiche ai file in questa chat") { onDecision(.allowSimilar) }.disabled(request.isDiffPending)
        case nil: EmptyView()
        }
    }
}

private struct PlanRequestView: View {
    let request: PendingRequest
    let onDecision: (RequestDecision) -> Void

    var body: some View {
        Label("Piano proposto da Claude", systemImage: "list.bullet").font(.headline)
        ScrollView {
            MarkdownText(source: request.input["plan"] as? String ?? "")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 300)
        .fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Approva") { onDecision(.allow) }
                .buttonStyle(.borderedProminent)
            Button("Continua a pianificare") {
                onDecision(.deny("L'utente vuole continuare a pianificare. Chiedi che cosa cambiare nel piano."))
            }
        }
    }
}

private struct QuestionRequestView: View {
    struct Question: Identifiable {
        let text: String
        let options: [(label: String, description: String, preview: String)]
        let allowsSeveral: Bool
        var id: String { text }
    }

    let request: PendingRequest
    let onDecision: (RequestDecision) -> Void
    @State private var chosen: [String: Set<String>] = [:]
    @State private var other: [String: String] = [:]

    private var questions: [Question] {
        (request.input["questions"] as? [JSONObject] ?? []).compactMap { q in
            guard let text = q["question"] as? String else { return nil }
            let options = (q["options"] as? [JSONObject] ?? []).compactMap { o in
                (o["label"] as? String).map { (label: $0, description: o["description"] as? String ?? "", preview: o["preview"] as? String ?? "") }
            }
            return Question(text: text, options: options, allowsSeveral: q["multiSelect"] as? Bool ?? false)
        }
    }

    private func answer(_ q: Question) -> String {
        let free = (other[q.text] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let labels = q.options.map(\.label).filter { chosen[q.text]?.contains($0) ?? false }
        return (labels + (free.isEmpty ? [] : [free])).joined(separator: ", ")
    }

    var body: some View {
        ForEach(questions) { q in
            VStack(alignment: .leading, spacing: 8) {
                Text(q.text).font(.headline)
                ForEach(q.options, id: \.label) { option in
                    row(option, of: q)
                    if !option.preview.isEmpty, chosen[q.text]?.contains(option.label) ?? false { DetailText(text: option.preview) }
                }
                TextField("Altra risposta", text: Binding { other[q.text] ?? "" } set: { new in
                    other[q.text] = new
                    if !q.allowsSeveral, !new.isEmpty { chosen[q.text] = [] }
                })
                .textFieldStyle(.roundedBorder)
            }
        }
        HStack {
            Button("Invia risposta") {
                onDecision(.answer(Dictionary(questions.map { ($0.text, answer($0)) }) { $1 }))
            }
            .buttonStyle(.borderedProminent)
            .disabled(questions.contains { answer($0).isEmpty })
            Button("Non rispondere") { onDecision(.deny("L'utente preferisce non rispondere.")) }
        }
    }

    private func row(_ option: (label: String, description: String, preview: String), of q: Question) -> some View {
        let isOn = chosen[q.text]?.contains(option.label) ?? false
        return Button {
            if q.allowsSeveral {
                chosen[q.text, default: []].formSymmetricDifference([option.label])
            } else {
                chosen[q.text] = [option.label]
                other[q.text] = ""
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: q.allowsSeveral ? (isOn ? "checkmark.square.fill" : "square") : (isOn ? "largecircle.fill.circle" : "circle"))
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label)
                    if !option.description.isEmpty {
                        Text(option.description).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
