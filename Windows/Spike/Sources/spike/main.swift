import ClaudeCollection
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
Task { @MainActor in exit(await Spike.run(arguments)) }
RunLoop.main.run()
