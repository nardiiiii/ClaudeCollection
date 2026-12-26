import SwiftUI

// MARK: - List

/// Floats above the composer, over the conversation: the opaque background keeps the messages from showing through.
struct SlashCommandList: View {
    let commands: [SlashCommand]?          // results already filtered; nil = still loading
    @Binding var selection: SlashCommand.ID?
    let onChoose: (SlashCommand) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.self) private var environment

    private static let rowHeight: CGFloat = 30
    private static let maxRows = 8
    private static let padding: CGFloat = 4
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    /// Fixed, so the parent knows the total height: one line for the loading and empty states.
    private var height: CGFloat {
        let rows = commands.map { min(Self.maxRows, $0.count) } ?? 0
        return CGFloat(max(rows, 1)) * Self.rowHeight + 2 * Self.padding
    }

    var body: some View {
        Group {
            if let commands, !commands.isEmpty {
                list(commands)
            } else {
                status
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(.background, in: shape)
        .background(.background.secondary, in: shape)
        .overlay(shape.strokeBorder(.separator))
    }

    private func list(_ commands: [SlashCommand]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(commands) { row($0) }
                }
                .padding(Self.padding)
            }
            .onChange(of: selection) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if commands == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Carico i comandi…").foregroundStyle(.secondary)
            }
        } else {
            Text("Nessun comando corrisponde. Puoi inviare comunque il messaggio.")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func row(_ command: SlashCommand) -> some View {
        let selected = command.id == selection
        let ink: Color = selected ? .onAccent(in: environment) : .primary
        let quiet: Color = selected ? ink.opacity(0.85) : .secondary
        return Button {
            onChoose(command)
        } label: {
            HStack(spacing: 6) {
                Text("/\(command.name)").fontWeight(.semibold).foregroundStyle(ink).fixedSize()
                if !command.argumentHint.isEmpty {
                    Text(command.argumentHint).foregroundStyle(quiet).lineLimit(1).frame(maxWidth: 180, alignment: .leading).fixedSize(horizontal: command.argumentHint.count < 24, vertical: false)
                }
                Text(command.description)
                    .foregroundStyle(quiet)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                Spacer(minLength: 8)
                if command.isTerminalOnly {
                    Label("Solo nel terminale", systemImage: "terminal").font(.caption).foregroundStyle(quiet).fixedSize()
                }
                if !command.origin.isEmpty {
                    Text(command.origin).font(.caption).foregroundStyle(quiet).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: Self.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(command.description)
        .onHover { if $0 { selection = command.id } }
        .accessibilityLabel(spokenLabel(command))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(command.id)
    }

    private func spokenLabel(_ command: SlashCommand) -> String {
        [ "/\(command.name)", command.description, command.isTerminalOnly ? "solo nel terminale" : "" ]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
