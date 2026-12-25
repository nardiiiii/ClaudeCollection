import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct DestinationTests {
    @Test func keepsSavedChoices() {
        #expect(TerminalApp(rawValue: "Terminal") == .terminal)
        #expect(TerminalApp(rawValue: "iTerm") == .iterm)
        #expect(TerminalApp(rawValue: "App") == .app)
        #expect(TerminalApp(rawValue: "") == nil) // never chosen: ask
        #expect(TerminalApp.allCases.first == .app) // preselected in the question
    }

    @Test func resumesById() {
        #expect(ChatRequest.resume(id: "abc", title: nil).arguments == ["--resume", "abc"])
        #expect(ChatRequest.new.arguments == [])
    }
}
