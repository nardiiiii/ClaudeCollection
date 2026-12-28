using System.ComponentModel;
using System.Diagnostics;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;

namespace ClaudeCollection.Terminal;

/// Opens Claude Code, or a shell in a folder, in Windows Terminal, or in the console of the system. No shell ever reads the arguments.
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

    /// Opens a shell in the folder: the default profile of Windows Terminal, or PowerShell if it is not installed.
    public static void OpenFolder(string directory)
    {
        if (!Directory.Exists(directory)) return;
        var info = new ProcessStartInfo("wt.exe") { UseShellExecute = false, WorkingDirectory = directory };
        info.ArgumentList.Add("-d");
        info.ArgumentList.Add(Escape(directory));
        try { Process.Start(info); }
        catch (Win32Exception)
        {
            var shell = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
            Process.Start(new ProcessStartInfo(shell) { UseShellExecute = false, WorkingDirectory = directory });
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
