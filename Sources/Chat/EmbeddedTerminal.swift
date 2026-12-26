import SwiftTerm
import SwiftUI

/// Claude Code's own interface for a chat. The view outlives the screen, so changing project does not end it.
@MainActor
final class ClaudeTerminal: NSObject, TerminalSession {
    let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
    private(set) var isWorking = false
    private(set) var isWaiting = false
    private let onChange: @MainActor () -> Void
    private let onExit: @MainActor () -> Void
    private var hasEnded = false
    private var reportsStatus = false

    init(installation: ClaudeInstallation, arguments: [String], directory: String,
         onChange: @escaping @MainActor () -> Void, onExit: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        self.onExit = onExit
        super.init()
        view.processDelegate = self
        view.setAccessibilityLabel("Terminale di Claude Code")
        var env = installation.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        // Left over from the shell that provided the environment.
        env["TERM_PROGRAM"] = nil
        env["TERM_PROGRAM_VERSION"] = nil
        view.startProcess(executable: installation.binary, args: arguments,
                          environment: env.map { "\($0)=\($1)" }, currentDirectory: directory)
    }

    func terminate() {
        let pid = view.process.shellPid
        view.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if let self, !hasEnded, pid > 0 { kill(pid, SIGKILL) }
        }
    }

    private func update(working: Bool, waiting: Bool) {
        guard working != isWorking || waiting != isWaiting else { return }
        isWorking = working
        isWaiting = waiting
        onChange()
    }

    private func ended() {
        guard !hasEnded else { return }
        hasEnded = true
        onExit()
    }
}

extension ClaudeTerminal: LocalProcessTerminalViewDelegate {
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        if !reportsStatus { update(working: TerminalTitle.showsWork(title), waiting: false) }
    }

    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
        reportsStatus = reportsStatus || !records.isEmpty
        update(working: records.contains { $0.state == .working }, waiting: records.contains { $0.state == .blocked })
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) { ended() }
    func processFailedToStart(source: TerminalView, error: LocalProcessError) { ended() }
}

struct EmbeddedTerminalView: NSViewRepresentable {
    let terminal: ClaudeTerminal

    /// The terminal view moves between containers, because SwiftUI discards its own on every project change.
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if terminal.view.superview !== container { attach(to: container) }
    }

    private func attach(to container: NSView) {
        container.subviews.forEach { $0.removeFromSuperview() }
        let v = terminal.view
        v.frame = container.bounds
        v.autoresizingMask = [.width, .height]
        container.addSubview(v)
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
    }
}

extension ChatBackend {
    static func live(id: String, path: String, installation: ClaudeInstallation, extra: [String]) -> ChatBackend {
        ChatBackend(
            start: { start, mode, model, onEvents, onExit in
                try ClaudeProcess(installation: installation,
                                  arguments: ClaudeProtocol.streamArguments(start, mode: mode, model: model, extra: extra),
                                  directory: path, onEvents: onEvents, onExit: onExit)
            },
            openTerminal: { start, mode, model, onChange, onExit in
                ClaudeTerminal(installation: installation,
                               arguments: ClaudeProtocol.interactiveArguments(start, mode: mode, model: model, extra: extra),
                               directory: path, onChange: onChange, onExit: onExit)
            },
            transcript: { TranscriptReader.url(session: id, project: path) })
    }
}
