import Foundation

extension ToolCall {
    /// The description Claude gave the command, else the command itself on one line.
    var agentTitle: String {
        guard let text = input["description"] as? String, !text.isEmpty else { return "Agente" }
        return text
    }

    var agentType: String { input["subagent_type"] as? String ?? "general-purpose" }

    var agentStatus: String {
        let status = switch shownOutcome {
        case .running: "al lavoro"
        case .succeeded: "ha finito"
        case .failed: "non riuscito"
        case .denied: "rifiutato"
        case .interrupted: "interrotto"
        }
        guard let actions = agent?.actions, actions > 0 else { return status }
        return "\(status), \(actions == 1 ? "1 azione" : "\(actions) azioni")"
    }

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

/// The file that collects what a command in the background writes.
enum ShellFile {
    enum Reading {
        case unchanged, missing
        case read(text: String, isCut: Bool, size: Int)
    }

    private static let tailLength = 64 * 1024

    /// Only the end of the file: a command can write far more than what is shown.
    static func read(_ file: URL, knownSize: Int?) -> Reading {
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
        return .read(text: String(decoding: data, as: UTF8.self), isCut: isCut, size: size)
    }
}
