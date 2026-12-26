using System.Net;
using Microsoft.UI.Dispatching;
using Velopack;
using Velopack.Sources;

namespace ClaudeCollection.Updates;

/// Finds the releases of the Windows edition on GitHub and installs them. Lives as long as the app, so checks go on with the window hidden.
sealed class Updater
{
    public enum Stage { Idle, Installing, Failed }

    public const string Page = "https://github.com/nardiiiii/ClaudeCollection/releases";
    static readonly TimeSpan interval = TimeSpan.FromMinutes(15);

    readonly UpdateManager manager = new(Source());
    readonly DispatcherQueue queue = DispatcherQueue.GetForCurrentThread();
    readonly CancellationTokenSource stop = new();
    UpdateInfo? found;
    string? lastAnnounced;

    /// The version offered to the user: null once dismissed.
    public string? Version { get; private set; }
    public Stage State { get; private set; }
    /// From 0 to 100.
    public int Progress { get; private set; }
    public event Action? Changed;

    /// A copy unpacked by hand has nothing that can replace it.
    public bool CanInstall => manager.IsInstalled;
    public string InstalledVersion => manager.CurrentVersion?.ToString() ?? typeof(Updater).Assembly.GetName().Version?.ToString(3) ?? "";

    /// A release without the Windows edition is skipped by GithubSource, which looks at the last ten.
    static IUpdateSource Source()
    {
        // Only in the packages made to try the updates. Whoever can write here could replace the app itself.
        var trial = Path.Combine(AppContext.BaseDirectory, "prova-aggiornamenti.txt");
        return File.Exists(trial)
            ? new SimpleFileSource(new DirectoryInfo(Environment.ExpandEnvironmentVariables(File.ReadAllText(trial).Trim())))
            : new GithubSource(Page[..Page.LastIndexOf('/')], null, false);
    }

    /// The periodic check: a failure never disturbs the user, and each version is announced once.
    public async void Start()
    {
        if (!CanInstall) return;
        try
        {
            while (true)
            {
                try
                {
                    var update = await manager.CheckForUpdatesAsync();
                    if (update != null && State != Stage.Installing && update.TargetFullRelease.Version.ToString() != lastAnnounced) Announce(update);
                }
                catch (Exception) when (!stop.IsCancellationRequested) { } // a slow network also ends as "cancelled"
                await Task.Delay(interval, stop.Token);
            }
        }
        catch (OperationCanceledException) { }
    }

    public void Stop() => stop.Cancel();

    /// The check asked by the user: offers also a version dismissed before. Null if there is nothing newer.
    public async Task<string?> CheckNow()
    {
        if (State == Stage.Installing) return Version;
        var update = await manager.CheckForUpdatesAsync();
        if (update == null) return null;
        Announce(update);
        return Version;
    }

    public static string Explain(Exception error) => error switch
    {
        HttpRequestException { StatusCode: HttpStatusCode.NotFound } => "GitHub non mostra nessuna versione pubblicata.",
        HttpRequestException { StatusCode: HttpStatusCode.Forbidden or HttpStatusCode.TooManyRequests } => "GitHub ha ricevuto troppe richieste da questa rete. Riprova più tardi.",
        HttpRequestException { StatusCode: { } status } => $"GitHub ha risposto con l'errore {(int)status}. Riprova più tardi.",
        HttpRequestException or TaskCanceledException => "GitHub non risponde. Controlla la connessione e riprova.",
        _ => "La risposta di GitHub non è leggibile.",
    };

    void Announce(UpdateInfo update)
    {
        found = update;
        lastAnnounced = Version = update.TargetFullRelease.Version.ToString();
        State = Stage.Idle;
        Changed?.Invoke();
    }

    public void Dismiss()
    {
        Version = null;
        Changed?.Invoke();
    }

    /// `quit` ends the app and runs what it receives when it is certain to end, or answers false if the user prefers to stay.
    public async Task Install(Func<Action, Task<bool>> quit)
    {
        if (found is not { } update || State == Stage.Installing) return;
        (State, Progress) = (Stage.Installing, 0);
        Changed?.Invoke();
        try
        {
            // The package is checked against its SHA-256 before it takes its final name: a download cut short is never installed.
            await manager.DownloadUpdatesAsync(update, percent => queue.TryEnqueue(() => { if (stop.IsCancellationRequested) return; Progress = percent; Changed?.Invoke(); }), stop.Token);
            // Another program replaces the files once this one has ended, then opens the app again.
            if (await quit(() => manager.WaitExitThenApplyUpdates(update.TargetFullRelease))) return;
            State = Stage.Idle;
        }
        catch (Exception e)
        {
            if (stop.IsCancellationRequested) return; // the window is going away
            Log.Write(e);
            State = Stage.Failed;
        }
        Changed?.Invoke();
    }
}
