import SwiftUI

/// Mode, model and context of a chat open on the Mac, shown under the message box.
/// Everything comes from `fields`: the Mac decides the lists, so none is written here.
struct ChatOptions: View {
    let session: MacSession
    let project: String
    let chat: String
    let fields: RemoteChatFields
    @Environment(AppModel.self) private var model
    @State private var showsContext = false
    @State private var showsModes = false
    @State private var showsModels = false

    /// Without write access the Mac would refuse the change, so the controls only show the state.
    private var canChange: Bool { session.canWrite && session.isLinked }

    var body: some View {
        if fields.isLive {
            VStack(alignment: .leading, spacing: 4) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        if let mode = fields.mode { modeControl(mode) }
                        if fields.modelName != nil || !fields.models.isEmpty { modelControl }
                        if let context = fields.context { contextControl(context) }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .scrollIndicators(.hidden)

                if fields.mode?.skipsEveryRequest == true {
                    Label("Accesso completo: Claude non chiede conferme", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            .font(.callout)
            .buttonStyle(.borderless)
        }
    }

    // MARK: Mode and model

    /// A panel, not a Menu: when a menu closes the system takes its label away for a moment, and the whole row flashes.
    private func choice(_ title: String, _ label: String, symbol: String, isShown: Binding<Bool>, options: [Option], onChoose: @escaping (String) -> Void) -> some View {
        Button { isShown.wrappedValue = true } label: { chip(Label(label, systemImage: symbol)) }
            .disabled(!canChange || options.isEmpty)
            .accessibilityLabel("\(title): \(label)")
            .popover(isPresented: isShown) {
                OptionPanel(title: title, options: options) { value in
                    isShown.wrappedValue = false
                    onChoose(value)
                }
                .presentationCompactAdaptation(.popover)
            }
    }

    /// Only the modes the Mac offers: full access is never among them on the phone.
    private func modeControl(_ mode: RemoteChatFields.Mode) -> some View {
        choice("Permessi", mode.label, symbol: mode.symbol, isShown: $showsModes,
               options: fields.modes.map { Option(value: $0.value, name: $0.label, symbol: $0.symbol, isOn: $0.value == mode.value) }) { value in
            guard value != mode.value else { return }
            model.act("chat.setMode", ["project": project, "chat": chat, "mode": value], on: session)
        }
    }

    private var modelControl: some View {
        // The older ones last, as on the Mac.
        let models = fields.models.filter { !$0.isSecondary } + fields.models.filter(\.isSecondary)
        return choice("Modello", fields.modelName ?? "Modello", symbol: "cpu", isShown: $showsModels,
                      options: models.map { Option(value: $0.value, name: $0.name, note: $0.isDefault ? "Predefinito" : nil, isOn: $0.value == fields.modelValue) }) { value in
            guard value != fields.modelValue else { return }
            model.act("chat.setModel", ["project": project, "chat": chat, "model": value], on: session)
        }
    }

    // MARK: Context

    private func contextControl(_ c: RemoteChatFields.Context) -> some View {
        let percent = min(100, max(0, Int(c.percentage.rounded())))
        let label = "Contesto \(percent)%"
        return Button {
            showsContext = true
        } label: {
            chip(Label {
                Text(label).monospacedDigit()
            } icon: {
                if c.isNearlyFull { Image(systemName: "exclamationmark.triangle.fill") }
            })
            .foregroundStyle(c.isNearlyFull ? Color.orange : Color.secondary)
        }
        .accessibilityLabel("Contesto occupato al \(percent) per cento" + (c.isNearlyFull ? ", quasi pieno" : ""))
        .popover(isPresented: $showsContext) { contextPopover(c).presentationCompactAdaptation(.popover) }
    }

    private func contextPopover(_ c: RemoteChatFields.Context) -> some View {
        // A capacity of 0 would make the bar undefined: treat it as 1 and never show more than full.
        let total = max(c.capacity, 1), used = min(c.used, total)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Contesto").font(.headline)
            ProgressView(value: Double(used), total: Double(total))
            Text("\(used.formatted()) token su \(c.capacity.formatted())")
                .monospacedDigit()
            if c.isNearlyFull {
                Text("Il contesto è quasi pieno. Puoi compattare la conversazione o iniziarne una nuova.")
                    .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button("Compatta la conversazione") {
                model.act("chat.send", ["project": project, "chat": chat, "text": "/compact"], on: session)
                showsContext = false
            }
            .buttonStyle(.bordered)
            .disabled(!fields.canSend || !canChange)
        }
        .font(.callout)
        .padding()
        .frame(idealWidth: 300, maxWidth: 360, alignment: .leading)
    }

    // MARK: Look

    /// Each control is at least 44 points high, and the tap covers all of it.
    private func chip<Content: View>(_ content: Content) -> some View {
        content
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

private struct Option: Identifiable {
    let value: String, name: String
    var symbol: String?
    var note: String?
    let isOn: Bool
    var id: String { value }
}

/// The choices of a setting, with the present one marked.
private struct OptionPanel: View {
    let title: String
    let options: [Option]
    let onChoose: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                ForEach(options) { option in
                    Button { onChoose(option.value) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark").opacity(option.isOn ? 1 : 0).accessibilityHidden(true)
                            if let symbol = option.symbol { Image(systemName: symbol).foregroundStyle(.secondary).frame(minWidth: 24).accessibilityHidden(true) }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.name)
                                if let note = option.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option.isOn ? .isSelected : [])
                }
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .font(.body)
        .foregroundStyle(.primary)
        .frame(idealWidth: 300, maxWidth: 360)
    }
}

extension View {
    /// By dragging the conversation down or touching it, as in Messages.
    func dismissesKeyboard() -> some View {
        scrollDismissesKeyboard(.interactively).onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// Asks for a new name of a chat. `title` is the present one.
    func renamesChat(isPresented: Binding<Bool>, session: MacSession, project: String, chat: String, title: String) -> some View {
        modifier(RenamesChat(isPresented: isPresented, session: session, project: project, chat: chat, title: title))
    }
}

private struct RenamesChat: ViewModifier {
    let isPresented: Binding<Bool>
    let session: MacSession
    let project: String
    let chat: String
    let title: String
    @Environment(AppModel.self) private var model
    @State private var name = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    func body(content: Content) -> some View {
        content
            // Start from the present name each time: a previous, cancelled edit must not stay.
            .onChange(of: isPresented.wrappedValue) { _, shown in
                if shown { name = title }
            }
            .alert("Rinomina la chat", isPresented: isPresented) {
                TextField("Nome", text: $name)
                Button("Annulla", role: .cancel) {}
                Button("Rinomina") {
                    // An empty name is refused on the Mac too; an unchanged one needs no action.
                    guard !trimmed.isEmpty, trimmed != title else { return }
                    model.act("chat.rename", ["project": project, "chat": chat, "title": trimmed], on: session)
                }
                .disabled(trimmed.isEmpty)
            }
    }
}
