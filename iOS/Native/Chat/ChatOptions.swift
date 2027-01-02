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

    // MARK: Mode

    @ViewBuilder
    private func modeControl(_ mode: RemoteChatFields.Mode) -> some View {
        if canChange {
            Menu {
                Picker("Permessi", selection: modeBinding) {
                    ForEach(fields.modes) { m in
                        Label(m.label, systemImage: m.symbol).tag(m.value)
                    }
                }
            } label: {
                chip(Label(mode.label, systemImage: mode.symbol))
            }
        } else {
            chip(Label(mode.label, systemImage: mode.symbol))
        }
    }

    private var modeBinding: Binding<String> {
        Binding(get: { fields.mode?.value ?? "" }, set: { value in
            // Only the modes the Mac offers: full access is never among them on the phone.
            guard value != fields.mode?.value, fields.modes.contains(where: { $0.value == value }) else { return }
            model.act("chat.setMode", ["project": project, "chat": chat, "mode": value], on: session)
        })
    }

    // MARK: Model

    @ViewBuilder
    private var modelControl: some View {
        let title = fields.modelName ?? "Modello"
        if canChange && !fields.models.isEmpty {
            Menu {
                Picker("Modello", selection: modelBinding) {
                    ForEach(fields.models.filter { !$0.isSecondary }) { modelRow($0) }
                }
                let secondary = fields.models.filter { $0.isSecondary }
                if !secondary.isEmpty {
                    Menu("Altri modelli") {
                        Picker("Altri modelli", selection: modelBinding) {
                            ForEach(secondary) { modelRow($0) }
                        }
                    }
                }
            } label: {
                chip(Label(title, systemImage: "cpu"))
            }
        } else {
            chip(Label(title, systemImage: "cpu"))
        }
    }

    private func modelRow(_ m: RemoteChatFields.Model) -> some View {
        Text(m.isDefault ? "\(m.name) · Predefinito" : m.name).tag(m.value)
    }

    private var modelBinding: Binding<String> {
        Binding(get: { fields.modelValue ?? "" }, set: { value in
            guard value != fields.modelValue, fields.models.contains(where: { $0.value == value }) else { return }
            model.act("chat.setModel", ["project": project, "chat": chat, "model": value], on: session)
        })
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

extension View {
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
