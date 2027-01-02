import SwiftUI
import UIKit

/// The settings of a chat, behind one button beside the message box: mode, model and context.
/// Everything comes from `fields`: the Mac decides the lists, so none is written here.
struct ChatOptions: View {
    let writer: ChatWriter
    /// Nil for a new chat or until the conversation is loaded.
    let fields: RemoteChatFields?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    /// Without write access the Mac would refuse the change, so the panel only shows the state.
    private var canChange: Bool { session.canWrite && session.isLinked }
    private var session: MacSession { writer.session }
    private var isLive: Bool { fields?.isLive == true }
    private var isNearlyFull: Bool { fields?.context?.isNearlyFull == true }
    private var isOpen: Binding<Bool> { Binding { writer.wantsOptions && isLive } set: { writer.wantsOptions = $0 } }

    var body: some View {
        Button { Task { await writer.showOptions(isOpen: isLive) } } label: {
            // Orange says that the context is running out, which would otherwise stay hidden.
            Group { if writer.isOpening { ProgressView() } else { Image(systemName: "gearshape") } }.frame(width: 24, height: 24)
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .tint(isNearlyFull ? .orange : .secondary)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // the symbol, in a button of a fixed size
        .accessibilityLabel("Impostazioni della chat")
        .accessibilityValue([fields?.mode?.label, fields?.modelName, isNearlyFull ? "contesto quasi pieno" : nil].compactMap { $0 }.joined(separator: ", "))
        .disabled(!isLive && (!session.isLinked || writer.isSending))
        .popover(isPresented: isOpen) { if let fields { panel(fields).presentationCompactAdaptation(.popover) } }
    }

    private func panel(_ fields: RemoteChatFields) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Only the modes the Mac offers: full access is never among them on the phone.
                if let mode = fields.mode {
                    heading("Permessi")
                    if fields.modes.contains(where: { $0.value == mode.value }) == false { row(mode.label, symbol: mode.symbol, isOn: true) {} }
                    ForEach(fields.modes) { m in
                        row(m.label, symbol: m.symbol, isOn: m.value == mode.value) { change("chat.setMode", "mode", m.value) }
                    }
                    Divider().padding(.vertical, 10)
                }
                if fields.modelName != nil || !fields.models.isEmpty {
                    heading("Modello")
                    if !fields.models.contains(where: { $0.value == fields.modelValue }), let name = fields.modelName { row(name, isOn: true) {} }
                    // The older ones last, as on the Mac.
                    ForEach(fields.models.filter { !$0.isSecondary } + fields.models.filter(\.isSecondary)) { m in
                        row(m.name, note: m.isDefault ? "Predefinito" : nil, isOn: m.value == fields.modelValue) { change("chat.setModel", "model", m.value) }
                    }
                }
                if let context = fields.context {
                    Divider().padding(.vertical, 10)
                    contextPart(context, canCompact: fields.canSend && canChange)
                }
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .font(.body)
        .foregroundStyle(.primary)
        .frame(idealWidth: 300, maxWidth: 360)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.headline).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }

    private func row(_ name: String, symbol: String? = nil, note: String? = nil, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            writer.wantsOptions = false // if it goes wrong, the alert could not come over the panel
            if !isOn { action() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").opacity(isOn ? 1 : 0).accessibilityHidden(true)
                if let symbol, !textSize.isAccessibilitySize { Image(systemName: symbol).foregroundStyle(.secondary).frame(minWidth: 24).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canChange)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func change(_ action: String, _ key: String, _ value: String) {
        model.act(action, ["project": writer.project, "chat": writer.chat ?? "", key: value], on: session)
    }

    @ViewBuilder private func contextPart(_ c: RemoteChatFields.Context, canCompact: Bool) -> some View {
        // A capacity of 0 would make the bar undefined.
        let total = max(c.capacity, 1), used = min(c.used, total), percent = min(100, max(0, Int(c.percentage.rounded())))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Contesto").font(.headline)
                Spacer()
                Text("\(percent)%").monospacedDigit().foregroundStyle(c.isNearlyFull ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            }
            .accessibilityElement(children: .combine)
            ProgressView(value: Double(used), total: Double(total)).tint(c.isNearlyFull ? .orange : .accentColor).accessibilityHidden(true)
            Text("\(used.formatted()) token su \(c.capacity.formatted())").font(.callout).monospacedDigit().foregroundStyle(.secondary)
            if c.isNearlyFull {
                Text("Il contesto è quasi pieno. Puoi compattare la conversazione o iniziarne una nuova.").font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Button("Compatta la conversazione") {
                writer.wantsOptions = false
                model.act("chat.send", ["project": writer.project, "chat": writer.chat ?? "", "text": "/compact"], on: session)
            }
            .buttonStyle(.bordered)
            .disabled(!canCompact)
        }
    }
}

/// A tap that hides the keyboard at once. The one of SwiftUI waits to know whether some text is being selected.
private struct InstantTap: UIGestureRecognizerRepresentable {
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer()
        tap.cancelsTouchesInView = false // buttons and links under it still work
        tap.delegate = context.coordinator
        return tap
    }

    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        guard recognizer.state == .ended else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool { false }
    }
}

extension View {
    /// By dragging the conversation down or touching it, as in Messages.
    func dismissesKeyboard() -> some View { scrollDismissesKeyboard(.interactively).gesture(InstantTap()) }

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
