using System.Runtime.InteropServices;
using ClaudeCollection.Views;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.XamlTypeInfo;
using Velopack;

namespace ClaudeCollection;

static class Program
{
    const string Name = @"Local\ClaudeCollection.Windows";

    [STAThread]
    static void Main(string[] arguments)
    {
        // First of all: the installer runs the app with arguments of its own, which end it here.
        // Without applying updates at startup: a second copy, opened by mistake, would close the first with its chats at work.
        VelopackApp.Build().SetArgs(arguments).SetAutoApplyOnStartup(false).Run();
        // Two copies would run two processes on the same conversation. The second one only brings the first to the front.
        using var mutex = new Mutex(true, Name, out var isFirst);
        using var activation = new EventWaitHandle(false, EventResetMode.AutoReset, Name + ".Activate");
        using var quit = new EventWaitHandle(false, EventResetMode.AutoReset, Name + ".Quit");
        // "--quit" ends the running copy as its menu does, asking first if a chat is at work.
        var isQuit = arguments.Contains("--quit");
        if (isFirst && isQuit) return;
        if (!isFirst)
        {
            AllowSetForegroundWindow(-1);
            (isQuit ? quit : activation).Set();
            return;
        }
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Application.Start(_ =>
        {
            var queue = DispatcherQueue.GetForCurrentThread();
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(queue));
            var app = new App();
            ThreadPool.RegisterWaitForSingleObject(activation, (_, _) => queue.TryEnqueue(app.BringToFront), null, -1, false);
            ThreadPool.RegisterWaitForSingleObject(quit, (_, _) => queue.TryEnqueue(app.Quit), null, -1, false);
        });
    }

    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int processId);
}

/// Without XAML files nobody generates the metadata that the standard controls look for.
sealed partial class App : Application, IXamlMetadataProvider
{
    readonly XamlControlsXamlMetaDataProvider provider = new();
    MainWindow? window;
    static bool isTracing;

    /// From here on every error is recorded, even if handled: when the app closes there is no one to show it to.
    public static void Closing() => isTracing = true;

    public App()
    {
        // Also what escapes from asynchronous code, which ends the app without passing from the handler below.
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Write(e.ExceptionObject);
        AppDomain.CurrentDomain.FirstChanceException += (_, e) => { if (isTracing) Log.Write("Durante la chiusura: " + e.Exception); };
        UnhandledException += (_, e) =>
        {
            Log.Write(e.Exception);
            e.Handled = true;
        };
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        Resources.MergedDictionaries.Add(new XamlControlsResources());
        window = new MainWindow();
        window.Activate();
    }

    public void BringToFront() => window?.BringToFront();
    public void Quit() => window?.Quit();

    public IXamlType GetXamlType(Type type) => provider.GetXamlType(type);
    public IXamlType GetXamlType(string fullName) => provider.GetXamlType(fullName);
    public XmlnsDefinition[] GetXmlnsDefinitions() => provider.GetXmlnsDefinitions();
}

/// Only errors of the app: never the text of a conversation.
static class Log
{
    public static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ClaudeCollection");

    public static void Write(object what)
    {
        try
        {
            Directory.CreateDirectory(Folder);
            var file = Path.Combine(Folder, "errori.log");
            if (File.Exists(file) && new FileInfo(file).Length > 1_000_000) File.Delete(file);
            File.AppendAllText(file, $"{DateTime.Now:s} {what}\n");
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
