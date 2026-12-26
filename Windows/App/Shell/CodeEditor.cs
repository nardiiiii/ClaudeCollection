using System.Diagnostics;

namespace ClaudeCollection.Shell;

/// Visual Studio Code, where its installers put it.
static class CodeEditor
{
    static readonly string? program = new[] { Environment.SpecialFolder.LocalApplicationData, Environment.SpecialFolder.ProgramFiles, Environment.SpecialFolder.ProgramFilesX86 }
        .Select(folder => Path.Combine(Environment.GetFolderPath(folder), folder == Environment.SpecialFolder.LocalApplicationData ? "Programs" : "", "Microsoft VS Code", "Code.exe"))
        .FirstOrDefault(File.Exists);

    public static bool IsInstalled => program != null;

    public static void Open(string folder)
    {
        if (program == null) return;
        var info = new ProcessStartInfo(program) { UseShellExecute = false };
        info.ArgumentList.Add(folder);
        Process.Start(info)?.Dispose();
    }
}
