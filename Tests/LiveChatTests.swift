import Foundation
import Testing
@testable import ClaudeCollection

@MainActor
@Suite struct LiveChatTests {
    let world = FakeWorld()
    private func request(_ id: String, tool: String = "Write") -> ClaudeEvent {
        .request(PendingRequest(requestId: id, kind: .permission, toolName: tool, input: ["a": 1], suggestions: []))
    }

    @Test func queuesTheFirstMessageUntilReady() {
        let c = world.chat()
        c.prepare()
        #expect(c.state == .starting)
        c.send("ciao")
        #expect(world.transports[0].messages.isEmpty && !c.canSend)
        world.transports[0].becomeReady(mode: "auto")
        #expect(world.transports[0].messages == ["ciao"])
        #expect(c.state == .working && c.title == "ciao" && c.mode == .auto)
    }

    private let turnEnd = ClaudeEvent.turnEnded(isError: false, message: nil)

    @Test func messagesWrittenDuringAnAnswerLeaveOneAtATimeInOrder() {
        let (c, t) = world.readyChat()
        c.send("uno")
        c.draft = "due"
        c.sendDraft()
        t.onEvents([request("a")]) // also while Claude waits for the user
        c.sendOrQueue("tre")
        #expect(t.messages == ["uno"] && c.items.count == 1 && c.draft.isEmpty)
        t.onEvents([turnEnd])
        #expect(t.messages == ["uno", "due"] && c.queue.map(\.text) == ["tre"] && c.state == .working)
        t.onEvents([turnEnd])
        #expect(t.messages == ["uno", "due", "tre"] && c.queue.isEmpty)
    }

    /// It is written in the background, while the user may already be going on.
    @Test func suggestionLastsUntilTheNextMessageAndIsIgnoredWhenLate() {
        let (c, t) = world.readyChat()
        c.send("uno")
        t.onEvents([turnEnd, .suggestion("sì, procedi")])
        #expect(c.suggestion == "sì, procedi")
        c.send("due")
        #expect(c.suggestion == nil)
        t.onEvents([.suggestion("sì, procedi")])
        #expect(c.suggestion == nil)
    }

    @Test func queueStopsAfterAnInterruptionOrAnErrorWithoutLosingMessages() {
        let (c, t) = world.readyChat()
        c.send("uno")
        c.sendOrQueue("due")
        c.sendOrQueue("tre")
        c.interrupt()
        t.onEvents([turnEnd])
        #expect(t.messages == ["uno"] && c.queue.count == 2 && c.canSend)
        c.sendQueued(c.queue[1].id)
        t.onEvents([.turnEnded(isError: true, message: "rete assente")])
        #expect(t.messages == ["uno", "tre"] && c.queue.map(\.text) == ["due"])
        c.send("quattro")
        t.exit(1)
        #expect(c.state == .failed && c.queue.map(\.text) == ["due"])
    }

    @Test func messageWrittenAfterStoppingGoesBeforeTheQueue() {
        let (c, t) = world.readyChat()
        c.send("uno")
        c.sendOrQueue("due")
        c.interrupt()
        c.sendOrQueue("invece")
        t.onEvents([turnEnd])
        #expect(t.messages == ["uno", "invece"] && c.queue.map(\.text) == ["due"])
    }

    /// A chat at work with a message Claude Code has, but has not read.
    private func chatWithDeliveredMessage() -> (LiveChat, FakeTransport, id: String) {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.takesQueue, .assistant([.toolUse(id: "b", name: "Bash", input: [:])], failure: nil)])
        c.sendOrQueue("aggiungi")
        return (c, t, c.queue[0].id)
    }

    @Test func queuedMessageEntersTheAnswerWhenClaudeReadsIt() {
        let (c, t, id) = chatWithDeliveredMessage()
        #expect(t.messages == ["vai", "aggiungi"] && c.items.count == 2)
        t.onEvents([.toolResults([ToolResult(toolUseID: "b", text: "", isError: false)]), .messageTaken(id)])
        #expect(c.items.map(\.summary) == ["utente:vai", "azione:Bash:succeeded", "utente:aggiungi"])
        #expect(c.queue.isEmpty && c.state == .working)
        t.onEvents([turnEnd])
        #expect(c.state == .ready && t.messages.count == 2)
    }

    @Test func chatStaysAtWorkBetweenAnAnswerAndTheQueuedMessage() {
        let (c, t, id) = chatWithDeliveredMessage()
        var events: [LiveChat.Event] = []
        c.onEvent = { events.append($1) }
        t.onEvents([turnEnd])
        #expect(c.state == .working && !events.contains(.finished))
        t.onEvents([.messageTaken(id), turnEnd])
        #expect(c.state == .ready && events.contains(.finished))
    }

    @Test func removingTheMessageThatWasAboutToStartFreesTheChat() {
        let (c, t, id) = chatWithDeliveredMessage()
        c.removeQueued(id)
        t.onEvents([turnEnd, .messageWithdrawn(id)])
        #expect(c.queue.isEmpty && c.state == .ready)
    }

    @Test func sendingAQueuedMessageAtOnceCutsTheAnswerShortWithoutAnError() {
        let (c, t, id) = chatWithDeliveredMessage()
        c.sendQueued(id)
        #expect(t.sent.last?.json["request"] as? NSDictionary == ["subtype": "interrupt", "send_now": true, "message_uuid": id])
        t.onEvents([.toolResults([ToolResult(toolUseID: "b", text: "no", isError: true)]), .turnEnded(isError: true, message: nil), .messageTaken(id)])
        #expect(c.items.map(\.summary) == ["utente:vai", "azione:Bash:interrupted", "avviso:interruption", "utente:aggiungi"])
        #expect(c.state == .working)
    }

    /// Claude Code would otherwise answer them right after the interruption.
    @Test func interruptingTakesBackTheMessagesNotReadYet() {
        let (c, t, id) = chatWithDeliveredMessage()
        c.interrupt()
        #expect((t.sent.last?.json["request"] as? JSONObject)?["cancel_queued"] as? Bool == true)
        t.onEvents([.messageWithdrawn(id), .turnEnded(isError: true, message: nil)])
        #expect(c.state == .ready && c.queue.map(\.text) == ["aggiungi"] && t.messages.count == 2)
        c.sendQueued(c.queue[0].id)
        #expect(t.messages.last == "aggiungi" && c.queue.isEmpty)
    }

    /// Older versions of Claude Code do not say when a message is read.
    @Test func withoutNewsFromClaudeSendingAtOnceStopsTheAnswerFirst() {
        let (c, t) = world.readyChat()
        c.send("uno")
        c.sendOrQueue("due")
        c.sendOrQueue("tre")
        c.sendQueued(c.queue[1].id)
        #expect(t.messages == ["uno"])
        t.onEvents([.turnEnded(isError: true, message: nil)])
        #expect(t.messages == ["uno", "tre"] && c.queue.map(\.text) == ["due"])
    }

    @Test func streamedTextIsReplacedNotRepeated() throws {
        let (c, t) = world.readyChat()
        c.send("ciao")
        let events = try fixture("turno-semplice")
        t.onEvents(Array(events.prefix(3)))
        c.flushStreamedText()
        #expect(c.items.map(\.summary) == ["utente:ciao", "claude…:Ciao!"])
        t.onEvents(Array(events.dropFirst(3)))
        #expect(c.items.map(\.summary) == ["utente:ciao", "claude:Ciao!"])
        #expect(c.state == .ready)
    }

    @Test func linksActionsToTheirResult() throws {
        let (c, t) = world.readyChat()
        c.send("vai")
        let events = try fixture("comando-con-consenso")
        let i = try #require(events.firstIndex { if case .request = $0 { true } else { false } })
        t.onEvents(Array(events[...i]))
        #expect(c.state == .waiting && c.isWaiting)
        c.respond(to: c.pending[0], .allow)
        #expect(c.state == .working)
        t.onEvents(Array(events[(i + 1)...]))
        #expect(c.items.contains { $0.summary == "azione:Bash:succeeded" })
        #expect(c.state == .ready)
    }

    @Test func statusRemembersAFailedTurnUntilTheNextMessage() {
        let (c, t) = world.readyChat()
        #expect(c.status == .empty)
        c.send("vai")
        t.onEvents([.turnEnded(isError: true, message: "no")])
        #expect(c.state == .ready && c.status == .failed)
        c.send("riprova")
        #expect(c.status == .working)
        t.onEvents([.turnEnded(isError: false, message: nil)])
        #expect(c.status == .ready)
    }

    /// A chat whose turn is over while an agent goes on in the background.
    private func chatWithBackgroundAgent() -> (LiveChat, FakeTransport) {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.assistant([.toolUse(id: "a", name: "Agent", input: [:]), .toolUse(id: "b", name: "Bash", input: [:])], failure: nil),
                    .agent(AgentUpdate(taskID: "k", toolUseID: "a", change: .started)),
                    .agent(AgentUpdate(taskID: "shell", toolUseID: "b", change: .started)),
                    .toolResults([ToolResult(toolUseID: "a", text: "avviato", isError: false, isLaunch: true)]),
                    .toolResults([ToolResult(toolUseID: "b", text: "", isError: false)]),
                    .turnEnded(isError: false, message: nil)])
        return (c, t)
    }

    @Test func backgroundAgentsKeepTheChatBusyUntilTheyEnd() {
        let (c, t) = chatWithBackgroundAgent()
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.running] && c.isBusy && c.canSend)
        c.suspend()
        #expect(!t.isClosed)
        t.onEvents([.agent(AgentUpdate(taskID: "k", toolUseID: nil, change: .ended(.failed)))])
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.failed] && !c.isBusy)
    }

    @Test func backgroundAgentsEndWithTheProcess() {
        let (c, t) = chatWithBackgroundAgent()
        t.exit(1)
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.interrupted] && !c.isBusy)
    }

    private func launched(_ task: String) -> ClaudeEvent {
        .toolResults([ToolResult(toolUseID: "s", text: "", isError: false, isLaunch: true, details: ToolDetails(backgroundTaskID: task))])
    }

    @Test func commandsInTheBackgroundKeepTheChatBusyUntilTheyEnd() {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.assistant([.toolUse(id: "s", name: "Bash", input: [:])], failure: nil), launched("k"), .turnEnded(isError: false, message: nil)])
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.running] && c.isBusy && c.canSend)
        c.suspend()
        #expect(!t.isClosed)
        t.onEvents([.agent(AgentUpdate(taskID: "k", toolUseID: nil, change: .ended(.interrupted)))])
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.interrupted] && !c.isBusy)
    }

    /// Otherwise the chat would stay busy forever.
    @Test(arguments: ["Bash", "PowerShell", "Monitor"])
    func commandThatEndsBeforeItsResultIsOver(tool: String) {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.assistant([.toolUse(id: "s", name: tool, input: [:])], failure: nil),
                    .agent(AgentUpdate(taskID: "k", toolUseID: "s", change: .started)),
                    .agent(AgentUpdate(taskID: "k", toolUseID: "s", change: .ended(.succeeded))),
                    launched("k"), .turnEnded(isError: false, message: nil)])
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.succeeded] && !c.isBusy)
    }

    @Test func tasksThatLeaveTheListOfClaudeAreOverEvenIfTheirEndWasMissed() {
        let (c, t) = chatWithBackgroundAgent()
        t.onEvents([.liveTasks([])])
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.running]) // not listed yet
        t.onEvents([.liveTasks(["k", "other"]), .liveTasks(["other"])])
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.interrupted] && !c.isBusy)
    }

    @Test func actionsBeforeAMessageReadDuringTheTurnEndWithIt() {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.takesQueue, .assistant([.toolUse(id: "a", name: "Agent", input: [:])], failure: nil)])
        c.draft = "altro"
        c.sendDraft()
        t.onEvents([.messageTaken(c.queue[0].id), .turnEnded(isError: false, message: nil)])
        #expect(!c.isBusy)
    }

    @Test func stoppingACommandWaitsForClaudeToReportItsEnd() async {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.assistant([.toolUse(id: "s", name: "Bash", input: [:])], failure: nil), launched("k"), .turnEnded(isError: false, message: nil)])
        let call = c.backgroundTasks[0], count = c.items.count
        async let stopped = c.stopTask(call)
        #expect(await eventually { t.asked.contains { $0.question == .stopTask("k") } })
        c.handle(.controlFailed("no", id: t.asked.last { $0.question == .stopTask("k") }!.id))
        #expect(await stopped == false)
        #expect(c.backgroundTasks.map(\.shownOutcome) == [.running] && c.items.count == count)
    }

    @Test func finishedAgentsLeaveAtTheNextMessage() {
        let (c, t) = chatWithBackgroundAgent()
        c.send("altro")
        #expect(c.backgroundTasks.map(\.id) == ["a"])
        t.onEvents([.agent(AgentUpdate(taskID: "k", toolUseID: "a", change: .ended(.succeeded)))])
        #expect(c.backgroundTasks.isEmpty)
    }

    @Test func answersEachRequestOnce() {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([request("a"), request("b")])
        let first = c.pending[0]
        c.respond(to: first, .allow)
        c.respond(to: first, .deny("no"))
        #expect(c.state == .waiting && c.pending.map(\.id) == ["b"])
        #expect(t.sent.filter { $0.json["type"] as? String == "control_response" }.count == 1)
    }

    @Test func denialIsShown() {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.assistant([.toolUse(id: "t", name: "Write", input: [:])], failure: nil), request("a")])
        c.respond(to: c.pending[0], .deny("no"))
        t.onEvents([.toolResults([ToolResult(toolUseID: "t", text: "no", isError: true)])])
        #expect(c.items.last?.summary == "azione:Write:denied")
    }

    @Test func answersQuestions() throws {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents(try fixture("domanda"))
        c.respond(to: c.pending[0], .answer(["Rosso o blu?": "Blu"]))
        let body = (t.sent.last?.json["response"] as? JSONObject)?["response"] as? JSONObject
        let input = try #require(body?["updatedInput"] as? JSONObject)
        #expect(input["answers"] as? [String: String] == ["Rosso o blu?": "Blu"])
        #expect((input["questions"] as? [Any])?.count == 1)
    }

    @Test func interruptionKeepsTextAndIsNotAnError() throws {
        let (c, t) = world.readyChat()
        var events: [LiveChat.Event] = []
        c.onEvent = { events.append($1) }
        c.send("scrivi")
        t.onEvents([request("a")])
        c.interrupt()
        #expect(c.pending.isEmpty && t.sent.last?.requestSubtype == "interrupt")
        t.onEvents(try fixture("interruzione"))
        #expect(c.items.map(\.summary) == ["utente:scrivi", "claude:**Il", "avviso:interruption"])
        #expect(c.state == .ready && c.canSend)
        #expect(!events.contains(.failed) && !events.contains(.finished))
    }

    @Test func interruptedActionIsNotAFailure() {
        let (c, t) = world.readyChat()
        c.send("vai")
        t.onEvents([.assistant([.toolUse(id: "a", name: "Bash", input: [:]), .toolUse(id: "b", name: "Read", input: [:])], failure: nil)])
        c.interrupt()
        t.onEvents([.toolResults([ToolResult(toolUseID: "a", text: "stop", isError: true)]), .turnEnded(isError: false, message: nil)])
        #expect(c.items.map(\.summary) == ["utente:vai", "azione:Bash:interrupted", "azione:Read:interrupted", "avviso:interruption"])
    }

    @Test func onlyTheLatestNoticeCanAct() {
        let (c, t) = world.readyChat()
        c.send("ciao")
        t.onEvents([.turnEnded(isError: true, message: "rete assente")])
        #expect(c.actionableNoticeID == c.items.last?.id)
        c.send("altro") // now "Invia di nuovo" would send this one
        t.onEvents([.assistant([.text("fatto")], failure: nil), .turnEnded(isError: false, message: nil)])
        #expect(c.canSend && c.actionableNoticeID == nil)
    }

    @Test func attachmentsAloneAreSentOnceAndAgainOnRetry() {
        let (c, t) = world.readyChat()
        #if os(Windows)
        let path = "C:\\tmp\\a b.png"
        #else
        let path = "/tmp/a b.png"
        #endif
        c.attach([URL(fileURLWithPath: path)])
        c.sendDraft()
        #expect(c.attachments.isEmpty)
        #expect(c.title == "a b.png")
        t.onEvents([.turnEnded(isError: true, message: "rete assente")])
        c.perform(.retry)
        #expect(t.messages == ["@\"\(path)\"", "@\"\(path)\""])
    }

    @Test func expiredLoginOffersTheTerminal() throws {
        let (c, t) = world.readyChat()
        c.send("ciao")
        t.onEvents(try fixture("accesso-scaduto"))
        guard case .notice(let n)? = c.items.last?.content else { Issue.record("no notice"); return }
        #expect(n.action == .login && c.items.count == 2 && c.canSend)
    }

    @Test func retrySendsAgainWithoutRepeatingTheMessage() {
        let (c, t) = world.readyChat()
        c.send("ciao")
        t.onEvents([.turnEnded(isError: true, message: "rete assente")])
        c.perform(.retry)
        #expect(t.messages == ["ciao", "ciao"])
        #expect(c.items.map(\.summary) == ["utente:ciao", "avviso:error"])
    }

    @Test func aNameGivenBeforeTheFirstMessageIsSavedOnceTheFileExists() throws {
        let (c, t) = world.readyChat()
        try c.rename("Il mio nome")
        c.send("ciao")
        let file = temporaryFolder().appendingPathComponent("c1.jsonl")
        try Data("{}\n".utf8).write(to: file)
        world.transcript = file
        t.onEvents([.turnEnded(isError: false, message: nil)])
        #expect(c.title == "Il mio nome")
        #expect(SessionScanner.readMeta(file).title == "Il mio nome")
    }

    @Test func unexpectedExitCanBeResumed() {
        let (c, t) = world.readyChat()
        c.send("ciao")
        world.transcript = URL(fileURLWithPath: "/x")
        t.exit(9)
        #expect(c.state == .failed)
        c.perform(.reopen)
        #expect(world.starts.last?.arguments == ["--resume", "c1"])
        world.transports[1].becomeReady()
        #expect(c.state == .ready)
        t.onEvents([.textDelta("vecchio")]) // the dead process has no say any more
        c.flushStreamedText()
        #expect(c.items.count == 2)
    }

    @Test func badOptionPointsToTheSettings() {
        let c = world.chat()
        c.prepare()
        world.transports[0].exit(1, "error: unknown option '--bogus'")
        guard case .notice(let n)? = c.items.last?.content else { Issue.record("no notice"); return }
        #expect(n.action == .openSettings && n.text.contains("--bogus"))
    }

    @Test func chosenModeSurvivesARestart() {
        let (c, t) = world.readyChat(mode: "auto")
        c.setMode(.plan)
        #expect(c.mode == .auto) // until Claude confirms
        t.onEvents([.modeChanged("plan")])
        #expect(c.mode == .plan)
        c.suspend()
        t.exit()
        c.send("ancora")
        #expect(world.starts.last?.mode == .plan)
    }

    @Test func refusedModeGoesBackToTheRealOne() {
        let (c, t) = world.readyChat(mode: "default")
        c.suspend()
        t.exit()
        c.setMode(.auto) // shown at once, because nothing is running
        c.prepare()
        world.transports[1].becomeReady(mode: "default")
        world.transports[1].onEvents([.controlFailed("auto mode unavailable for this model")])
        #expect(c.mode == .ask)
        guard case .notice? = c.items.last?.content else { Issue.record("no notice"); return }
        c.suspend()
        world.transports[1].exit()
        c.prepare()
        #expect(world.starts.last?.mode == .ask)
    }

    @Test func configuredModeIsNotForcedOnARestart() {
        let (c, t) = world.readyChat(mode: "auto")
        t.onEvents([.modeChanged("auto")])
        c.suspend()
        t.exit()
        c.prepare()
        #expect(world.starts.last?.mode == nil)
    }

    @Test func automaticModeIsTheDefaultUnlessClaudeStartsInAnother() {
        func start(reporting mode: String) -> LiveChat {
            let c = LiveChat(id: "c1", projectPath: "/tmp", configuredMode: nil, backend: world.backend)
            c.prepare()
            #expect(world.starts.last?.mode == .auto && c.shownMode == .auto)
            world.transports.last!.becomeReady(mode: mode)
            return c
        }
        #expect(start(reporting: "auto").mode == .auto)
        let refused = start(reporting: "default")
        #expect(refused.shownMode == .ask && refused.items.isEmpty)
        #expect(!world.transports.last!.sent.contains { $0.requestSubtype == "set_permission_mode" })
    }

    private static let models = [
        ClaudeModel(value: "default", resolved: "claude-opus-5-6", name: "Default"),
        ClaudeModel(value: "opus", resolved: "claude-opus-5-6", name: "Opus 5.6"),
        ClaudeModel(value: "haiku", resolved: "claude-haiku-5-5", name: "Haiku 5.5"),
    ]

    /// A ready chat that uses Opus, without touching the real preferences.
    private func chatWithModels() async -> (LiveChat, FakeTransport) {
        let c = LiveChat(id: "c1", projectPath: "/tmp", backend: world.backend, defaults: temporaryDefaults())
        c.prepare()
        let t = world.transports.last!
        t.onEvents([.models(Self.models)])
        t.becomeReady()
        #expect(await eventually { t.asked.count == 1 })
        t.onEvents([.answered(id: t.asked[0].id, ["totalTokens": 1, "maxTokens": 100, "model": "claude-opus-5-6"])])
        #expect(await eventually { c.modelName == "Opus 5.6" })
        return (c, t)
    }

    @Test func chosenModelSurvivesARestart() async {
        let (c, t) = await chatWithModels()
        c.setModel(Self.models[2])
        #expect(t.modelChanges.map(\.model) == ["haiku"])
        t.onEvents([.answered(id: t.modelChanges[0].id, ["model": "claude-haiku-5-5"])])
        c.suspend()
        t.exit()
        c.prepare()
        #expect(world.starts.map(\.model) == [nil, "haiku"])
        world.transports[1].becomeReady()
        #expect(world.transports[1].modelChanges.isEmpty) // it started with it
    }

    @Test func modelChosenWhileStartingIsSentBeforeTheMessage() {
        let c = LiveChat(id: "c1", projectPath: "/tmp", backend: world.backend, defaults: temporaryDefaults())
        c.send("ciao")
        c.setModel(Self.models[2])
        let t = world.transports[0]
        t.becomeReady()
        let order = t.sent.compactMap { if case .setModel = $0 { "model" } else if case .message = $0 { "message" } else { nil } }
        #expect(order == ["model", "message"])
    }

    @Test func refusedModelGoesBackToTheRealOne() async {
        let (c, t) = await chatWithModels()
        c.setModel(Self.models[2])
        t.onEvents([.controlFailed("not found", id: t.modelChanges[0].id)])
        #expect(c.modelName == "Opus 5.6")
        guard case .notice(let n)? = c.items.last?.content else { Issue.record("no notice"); return }
        #expect(n.text.contains("Haiku 5.5"))
    }

    /// The context asked before the change still names the old model.
    @Test func lateContextDoesNotUndoTheChosenModel() async {
        let (c, t) = await chatWithModels()
        c.send("ciao")
        t.onEvents([.turnEnded(isError: false, message: nil)])
        #expect(await eventually { t.asked.count == 2 })
        c.setModel(Self.models[2])
        t.onEvents([.answered(id: t.asked[1].id, ["totalTokens": 50, "maxTokens": 100, "model": "claude-opus-5-6"]),
                    .answered(id: t.modelChanges[0].id, ["model": "claude-haiku-5-5"])])
        #expect(await eventually { c.context?.used == 50 })
        #expect(c.modelName == "Haiku 5.5")
    }

    @Test func neverRunsTwoProcesses() {
        let (c, t) = world.readyChat()
        c.suspend()
        #expect(t.isClosed && c.canSend)
        c.send("subito")
        #expect(world.transports.count == 1) // the old one is still ending
        t.exit()
        #expect(world.transports.count == 2)
        world.transports[1].becomeReady()
        #expect(world.transports[1].messages == ["subito"])
    }

    // MARK: Embedded terminal

    @Test func switchWaitsForTheOldProcess() {
        let (c, t) = world.readyChat()
        c.switchToTerminal()
        #expect(world.terminals.isEmpty && c.state == .switching && !c.canSend)
        t.exit()
        #expect(world.terminals.count == 1 && c.surface == .embeddedTerminal)
        #expect(world.starts.last?.arguments == ["--session-id", "c1"]) // nothing saved yet
        world.transcript = URL(fileURLWithPath: "/x")
        c.switchToChat()
        #expect(world.terminals[0].isTerminated && c.surface == .embeddedTerminal)
        world.terminals[0].onExit()
        #expect(c.surface == .chat && c.canSend)
        c.send("rieccomi")
        #expect(world.starts.last?.arguments == ["--resume", "c1"])
    }

    @Test func terminalActivityCountsAsBusy() {
        let (c, t) = world.readyChat()
        c.switchToTerminal()
        t.exit()
        #expect(!c.isBusy)
        world.terminals[0].isWorking = true
        #expect(c.isBusy && !c.isWaiting)
        world.terminals[0].isWaiting = true
        #expect(c.isWaiting)
    }

    @Test func failedSwitchGoesBackToTheChat() {
        let (c, t) = world.readyChat()
        world.terminalFails = true
        c.switchToTerminal()
        t.exit()
        #expect(c.surface == .chat && c.terminal == nil && c.canSend)
    }

    @Test func readsWorkFromTheTitle() {
        #expect(TerminalTitle.showsWork("◐ Sea writing"))
        #expect(!TerminalTitle.showsWork("✳ Sea writing"))
        #expect(!TerminalTitle.showsWork(""))
    }

    // MARK: Activity, questions, diffs

    private func assistantTool(_ id: String, _ name: String, _ input: JSONObject = [:]) -> ClaudeEvent {
        .assistant([.toolUse(id: id, name: name, input: input)], failure: nil)
    }

    @Test func activityFollowsTheTurn() {
        let (c, _) = world.readyChat()
        #expect(c.activity == nil)
        c.send("ciao")
        let start = c.activity?.startedAt
        #expect(c.activity?.phase == .thinking)
        c.handle(.phase(.writing(tool: nil)))
        #expect(c.activity?.phase == .writing)
        c.handle(assistantTool("t1", "Bash"))
        c.handle(assistantTool("t2", "Read"))
        #expect(c.activity?.phase == .running(.init(id: "t2", name: "Read"), others: 1))
        c.handle(.toolResults([ToolResult(toolUseID: "t1", text: "", isError: false), ToolResult(toolUseID: "t2", text: "", isError: false)]))
        #expect(c.activity?.phase == .thinking && c.activity?.startedAt == start)
        c.handle(.turnEnded(isError: false, message: nil))
        #expect(c.activity == nil)
    }

    @Test func noActivityWhileTheUserHasToAnswer() {
        let (c, _) = world.readyChat()
        c.send("ciao")
        c.handle(.request(PendingRequest(requestId: "r", kind: .permission, toolName: "Bash", input: [:], suggestions: [])))
        #expect(c.activity == nil)
        c.respond(to: c.pending[0], .allow)
        #expect(c.activity?.phase == .thinking)
    }

    @Test func activityStartsWhileClaudeIsStillStarting() {
        let c = world.chat()
        c.send("ciao")
        #expect(c.activity?.phase == .thinking)
    }

    /// Questions are undocumented: whatever happens to them, the conversation goes on.
    @Test func failedQuestionDoesNotTouchTheChat() async {
        let (c, t) = world.readyChat()
        #expect(await eventually { !t.asked.isEmpty })
        async let refused = c.ask(.limits)
        #expect(await eventually { t.asked.contains { $0.question == .limits } })
        c.handle(.controlFailed("unsupported_request", id: t.asked.last!.id))
        #expect(await refused == nil)
        #expect(await c.ask(.limits, timeout: .milliseconds(20)) == nil)
        async let dropped = c.ask(.limits)
        #expect(await eventually { t.asked.filter { $0.question == .limits }.count == 3 })
        #expect(c.items.isEmpty && c.state == .ready)
        t.exit(1)
        #expect(await dropped == nil)
    }

    @Test func contextIsReadAgainAfterEachTurn() async {
        let (c, t) = world.readyChat()
        #expect(await eventually { t.asked.count == 1 })
        #expect(c.context == nil)
        c.handle(.answered(id: t.asked[0].id, ["totalTokens": 10, "maxTokens": 100, "model": "m"]))
        #expect(await eventually { c.context?.percentage == 10 })
        c.send("ciao")
        c.handle(.turnEnded(isError: false, message: nil))
        #expect(await eventually { t.asked.count == 2 })
        c.handle(.answered(id: t.asked[1].id, ["totalTokens": 85, "maxTokens": 100, "model": "m"]))
        #expect(await eventually { c.context?.isNearlyFull == true })
    }

    @Test func deniedChangeKeepsTheProposedDiff() async throws {
        let file = temporaryFolder().appendingPathComponent("a.txt")
        // Not atomically: on Windows the antivirus can hold the temporary file, and renaming it fails.
        try "uno\ndue\n".write(to: file, atomically: false, encoding: .utf8)
        let input: JSONObject = ["file_path": file.path, "old_string": "due", "new_string": "tre"]
        let (c, _) = world.readyChat()
        c.send("cambia")
        c.handle(assistantTool("t1", "Edit", input))
        c.handle(.request(PendingRequest(requestId: "r", kind: .permission, toolName: "Edit", input: input, suggestions: [])))
        #expect(c.pending[0].isDiffPending)
        #expect(await eventually { c.pending.first?.diff != nil })
        #expect(c.pending[0].diff?.hunks.first?.lines.last?.newNumber == 2)
        c.respond(to: c.pending[0], .deny("no"))
        guard case .tool(let call)? = c.items.last?.content else { Issue.record("no action"); return }
        #expect(call.outcome == .denied && call.diff?.source == .proposed && call.diff?.added == 1)
    }

    @Test func terminalOnlyCommandsAreRememberedForTheNextChat() {
        let defaults = temporaryDefaults()
        let first = LiveChat(id: "a", projectPath: "/tmp", backend: world.backend, defaults: defaults)
        first.handle(.terminalOnlyCommands(["doctor"]))
        let second = LiveChat(id: "b", projectPath: "/tmp", backend: world.backend, defaults: defaults)
        second.handle(.commands([SlashCommand(name: "doctor"), SlashCommand(name: "compact")]))
        #expect(second.commands?.map(\.isTerminalOnly) == [true, false])
    }
}
