using Microsoft.UI.Dispatching;

namespace ClaudeCollection.Model;

/// What changed in a watched folder since the last time it was told.
sealed class FolderChange
{
    /// The folders holding what changed.
    public HashSet<string> Folders { get; } = new(StringComparer.OrdinalIgnoreCase);
    /// Something appeared, went or has a new name; otherwise only the content of files changed.
    public bool Names { get; set; }
    /// Windows lost some changes: anything may be different.
    public bool Everything { get; set; }

    public void Add(FolderChange other)
    {
        Folders.UnionWith(other.Folders);
        Names |= other.Names;
        Everything |= other.Everything;
    }
}

/// Tells on the interface thread what changes in a folder and in those inside it, a few times a second at most.
sealed partial class FolderWatcher : IDisposable
{
    static readonly TimeSpan Pause = TimeSpan.FromMilliseconds(300);

    readonly FileSystemWatcher watcher;
    readonly DispatcherQueue queue;
    readonly HashSet<string> generated;
    readonly Action<FolderChange> changed;
    readonly Action lost;
    readonly Func<string, bool>? matters;
    readonly object gate = new();
    FolderChange? pending;
    volatile bool isDisposed;

    public string Folder { get; }

    /// Null if the folder cannot be watched, as on some network drives. `lost` says that the watching has ended by itself.
    /// `matters` takes the place of the usual rule; it is called on threads of the system.
    public static FolderWatcher? Start(string folder, IEnumerable<string> generated, Action<FolderChange> changed, Action lost,
        Func<string, bool>? matters = null)
    {
        FolderWatcher? made = null;
        try
        {
            made = new FolderWatcher(folder, generated, changed, lost, matters);
            made.watcher.EnableRaisingEvents = true;
            return made;
        }
        catch (Exception e) when (e is IOException or ArgumentException or UnauthorizedAccessException or System.ComponentModel.Win32Exception)
        {
            made?.Dispose();
            return null;
        }
    }

    FolderWatcher(string folder, IEnumerable<string> generated, Action<FolderChange> changed, Action lost, Func<string, bool>? matters)
    {
        Folder = folder;
        this.generated = new(generated, StringComparer.Ordinal);
        this.changed = changed;
        this.lost = lost;
        this.matters = matters;
        queue = DispatcherQueue.GetForCurrentThread();
        watcher = new FileSystemWatcher(folder)
        {
            IncludeSubdirectories = true, InternalBufferSize = 64 * 1024, // the most that also works on the network
            NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName | NotifyFilters.LastWrite | NotifyFilters.Size,
        };
        watcher.Created += (_, e) => Note(e.Name, true);
        watcher.Deleted += (_, e) => Note(e.Name, true);
        watcher.Changed += (_, e) => Note(e.Name, false);
        watcher.Renamed += (_, e) => { Note(e.OldName, true); Note(e.Name, true); };
        watcher.Error += (_, e) =>
        {
            Tell(c => c.Everything = true);
            if (e.GetException() is not InternalBufferOverflowException) queue.TryEnqueue(() => { if (!isDisposed) this.lost(); });
        };
    }

    void Note(string? path, bool isName)
    {
        if (path == null) { Tell(c => c.Everything = true); return; }
        if (!(matters?.Invoke(path) ?? Matters(path, isName))) return;
        var folder = Path.Combine(Folder, Path.GetDirectoryName(path) ?? "");
        Tell(c => { c.Folders.Add(folder); c.Names |= isName; });
    }

    /// The same rule as `FileIndex.matters`, applied here because installing packages can report thousands of files a second.
    bool Matters(string path, bool isName)
    {
        var parts = path.Split('\\');
        return !parts.SkipLast(1).Any(generated.Contains) && (isName || !generated.Contains(parts[^1]));
    }

    /// Called on threads of the system.
    void Tell(Action<FolderChange> add)
    {
        lock (gate)
        {
            var isFirst = pending == null;
            add(pending ??= new FolderChange());
            if (!isFirst) return;
        }
        _ = Task.Delay(Pause).ContinueWith(_ => queue.TryEnqueue(() =>
        {
            FolderChange? change;
            lock (gate) { change = pending; pending = null; }
            if (change != null && !isDisposed) changed(change);
        }), TaskScheduler.Default);
    }

    public void Dispose()
    {
        isDisposed = true;
        watcher.Dispose();
    }
}
