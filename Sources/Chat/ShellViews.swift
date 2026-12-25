import SwiftUI

extension ToolCall {
    /// The description Claude gave the command, else the command itself on one line.
    var shellTitle: String {
        if let text = input["description"] as? String, !text.isEmpty { return text }
        let command = (input["command"] as? String ?? "")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return command.isEmpty ? "Comando" : command
    }

    var shellStatus: String {
        switch shownOutcome {
        case .running: "aperto"
        case .succeeded: "ha finito"
        case .failed: "non riuscito"
        case .denied: "rifiutato"
        case .interrupted: "interrotto"
        }
    }
}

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
            let read = await Task.detached(priority: .utility) { ShellDetail.read(file, knownSize: known) }.value
            guard !Task.isCancelled else { return }
            if case .read(let new) = read { output = new }
        } else if isRunning, let text = await chat?.taskOutput(call) {
            let attributed = await Task.detached(priority: .utility) { ShellDetail.attributed(text) }.value
            guard !Task.isCancelled else { return }
            output = ShellOutput(text: attributed, isCut: false, size: nil)
        }
        hasTried = true
    }

    /// Only the end of the file: a command can write far more than the popover shows.
    nonisolated private static func read(_ file: URL, knownSize: Int?) -> ShellRead {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int else { return .missing }
        if size == knownSize { return .unchanged }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return .missing }
        defer { try? handle.close() }
        let start = max(0, size - tailLength)
        do { try handle.seek(toOffset: UInt64(start)) } catch { return .missing }
        var data = (try? handle.readToEnd()) ?? Data()
        let isCut = start > 0
        if isCut {
            // The first line may begin before the part that was read, so it is dropped. A progress bar can be a single line.
            data = data.firstIndex(of: 0x0A).map { Data(data[($0 + 1)...]) } ?? data
        }
        let text = attributed(String(decoding: data, as: UTF8.self))
        return .read(ShellOutput(text: text, isCut: isCut, size: size))
    }

    nonisolated private static let tailLength = 64 * 1024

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

private enum ShellRead {
    case unchanged, missing
    case read(ShellOutput)
}
