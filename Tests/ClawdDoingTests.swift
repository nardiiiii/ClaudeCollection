import Foundation
import Testing
@testable import ClaudeCollection

@MainActor
@Suite struct ClawdDoingTests {
    let world = FakeWorld()

    private func use(_ id: String, _ tool: String, _ input: JSONObject = [:]) -> ClaudeEvent { .assistant([.toolUse(id: id, name: tool, input: input)], failure: nil) }

    @Test func thinksOnHisFeetUntilTheWorkStarts() {
        let (c, t) = world.readyChat()
        #expect(c.clawdDoing.act == "idle")
        c.send("vai")
        #expect(c.clawdDoing.act == "ponder")
        t.onEvents([.phase(.writing(tool: "Edit"))])
        #expect(c.clawdDoing.act == "code")
        t.onEvents([.phase(.thinking)])
        let doing = c.clawdDoing
        #expect(doing.act == "think" && doing.task == "code")
        t.onEvents([.turnEnded(isError: false, message: nil)])
        #expect(c.clawdDoing.act == "done")
    }

    @Test func keepsHisComputerForTheWholeAnswer() {
        let (c, t) = world.readyChat()
        c.send("uno")
        let first = c.clawdDoing.computer
        t.onEvents([.phase(.writing(tool: nil))])
        #expect(c.clawdDoing.computer == first && c.clawdDoing.computer == first)
        t.onEvents([.turnEnded(isError: false, message: nil)])
        _ = c.clawdDoing
        c.send("due")
        #expect(c.clawdDoing.computer != first)
    }

    @Test func anInterruptionAndALimitEndDifferently() {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.phase(.writing(tool: "Bash"))])
        _ = c.clawdDoing
        c.interrupt()
        t.onEvents([.turnEnded(isError: true, message: nil)])
        #expect(c.clawdDoing.act == "pause")
        c.send("ancora")
        _ = c.clawdDoing
        t.onEvents([.assistant([], failure: .limit), .turnEnded(isError: true, message: "limite")])
        #expect(c.clawdDoing.act == "spent")
    }

    @Test func anAgentKeepsItsNumberUntilItEnds() {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([use("a", "Task"), use("b", "Task")])
        #expect(c.clawdDoing.helpers == [0, 1] && c.clawdDoing.act == "team")
        t.onEvents([.toolResults([ToolResult(toolUseID: "a", text: "no", isError: true)])])
        let doing = c.clawdDoing
        #expect(doing.helpers == [1] && doing.cut == [.init(id: 0, how: "failed")])
        t.onEvents([use("c", "Bash"), use("d", "Task")])
        #expect(c.clawdDoing.helpers == [1, 2] && c.clawdDoing.act == "command")
    }
}
