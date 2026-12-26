import Testing
@testable import ClaudeCollection

@Suite struct SessionScannerTests {
    @Test func encodesEveryNonAlphanumericCharacter() {
        #expect(SessionScanner.encode("/Users/me/Il mio.progetto_è") == "-Users-me-Il-mio-progetto--")
    }

    #if !ENGINE
    @Test func quotesForTheShell() {
        #expect(Launcher.shellQuote("l'app") == "'l'\\''app'")
    }
    #endif
}

@Suite struct ToolDescriptionTests {
    @Test func showsProjectFilesWithTheirRelativePath() {
        #if os(Windows)
        #expect(ToolDescription.displayPath("c:/p/alfa/src/a.swift", project: "C:\\p\\Alfa") == "src\\a.swift")
        #else
        #expect(ToolDescription.displayPath("/p/alfa/src/a.swift", project: "/p/alfa") == "src/a.swift")
        #expect(ToolDescription.displayPath("/p/alfabeto/a.swift", project: "/p/alfa") == "/p/alfabeto/a.swift")
        #endif
        #if canImport(Darwin)
        #expect(ToolDescription.displayPath("/private/tmp/a.swift", project: "/tmp") == "a.swift")
        #endif
    }
}
