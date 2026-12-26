using System.ComponentModel;
using System.Diagnostics;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;

namespace ClaudeCollection.Terminal;

/// Opens Claude Code in Windows Terminal, or in the console of the system. No shell ever reads the arguments.
static class ExternalTerminal
{
    public static void Open(JsonObject command)
    {
        var program = command.Text("program");
        var arguments = command.Texts("arguments").ToList();
        var directory = command.Text("directory");
        try { Process.Start(ForWindowsTerminal(program, arguments, directory)); }
        catch (Win32Exception)
        {
            var info = new ProcessStartInfo(program) { UseShellExecute = false, WorkingDirectory = directory };
            arguments.ForEach(info.ArgumentList.Add);
            Process.Start(info);
        }
    }

    static ProcessStartInfo ForWindowsTerminal(string program, IEnumerable<string> arguments, string directory)
    {
        var info = new ProcessStartInfo("wt.exe") { UseShellExecute = false, WorkingDirectory = directory };
        foreach (var argument in new[] { "-d", directory, program }.Concat(arguments)) info.ArgumentList.Add(Escape(argument));
        return info;
    }

    /// A semicolon would start another command of Windows Terminal.
    public static string Escape(string argument) => argument.Replace(";", "\\;");
}
