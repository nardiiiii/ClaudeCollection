import SwiftUI

// MARK: - Command in the background

/// The command, what it has written so far, and a way to stop it while it runs.
struct ShellDetail: View {
    let call: ToolCall
    @Environment(\.liveChat) private var chat
    @State private var output: ShellOutput?
    @State private var hasTried = false
    @State private var isStopping = false
    @State private var stopRefused = false
    @State private var isAtBottom = true

    private var isRunning: Bool { call.shownOutcome == .running }

    /// What to show instead of the output, if there is none to show.
    private var note: String? {
        guard let output else {
            guard hasTried else { return nil }
            return isRunning ? "Ancora nessun output" : "Output non più disponibile"
        }
        guard output.text.characters.isEmpty else { return nil }
        return isRunning ? "Ancora nessun output" : "Nessun output"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                AgentSymbol(outcome: call.shownOutcome)
                VStack(alignment: .leading, spacing: 1) {
                    Text(call.shellTitle).font(.headline).lineLimit(2)
                    Text(call.shellStatus).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if isRunning, chat?.canAnswer == true {
                    Button(action: stop) { Label("Interrompi", systemImage: "stop.fill") }
                        .disabled(isStopping)
                }
            }
            .padding(14)
            if isRunning, stopRefused {
                Text("Claude Code non ha interrotto il comando.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
            Divider()
            Text(call.input["command"] as? String ?? "")
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            Divider()
            if output?.isCut == true {
                Text("Sono mostrate solo le ultime righe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
            }
            ScrollView {
                Group {
                    if let note {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    } else if let output {
                        Text(output.text)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(isAtBottom ? .bottom : .top, for: .sizeChanges)
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY < 40 } action: { isAtBottom = $1 }
        }
        .frame(width: 520, height: 460)
        .task(id: isRunning) {
            await refresh()
            while isRunning, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await refresh()
            }
        }
    }

    private func stop() {
        guard let chat else { return }
        isStopping = true
        stopRefused = false
        Task {
            let stopped = await chat.stopTask(call)
            isStopping = false
            stopRefused = !stopped
        }
    }

    /// Reads the output file, or asks Claude Code for the output of a command without a file.
    private func refresh() async {
        if let file = call.details.backgroundOutput {
            let known = output?.size
            let read = await Task.detached(priority: .utility) { () -> ShellOutput? in
                guard case .read(let text, let isCut, let size) = ShellFile.read(file, knownSize: known) else { return nil }
                return ShellOutput(text: ShellDetail.attributed(text), isCut: isCut, size: size)
            }.value
            guard !Task.isCancelled else { return }
            if let read { output = read }
        } else if isRunning, let text = await chat?.taskOutput(call) {
            let attributed = await Task.detached(priority: .utility) { ShellDetail.attributed(text) }.value
            guard !Task.isCancelled else { return }
            output = ShellOutput(text: attributed, isCut: false, size: nil)
        }
        hasTried = true
    }

    nonisolated private static func attributed(_ text: String) -> AttributedString {
        AnsiText.hasCodes(text) ? AnsiText.attributed(text) : AttributedString(text)
    }
}

/// What the output shows: the end of a file, or the text Claude Code gave back.
private struct ShellOutput: Equatable {
    var text: AttributedString
    var isCut: Bool
    /// The size of the file when it was read, so that an unchanged file is not read again.
    var size: Int?
}
