using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.UI.Dispatching;

namespace ClaudeCollection.Engines;

/// A refusal of the engine. The message is already written for the user.
sealed class EngineException(string code, string message) : Exception(message)
{
    public string Code { get; } = code;
}

/// Talks to one engine: see specs/003-windows-port/contracts/engine.md. To be used from the thread of the interface.
sealed class EngineClient
{
    readonly DispatcherQueue queue = DispatcherQueue.GetForCurrentThread();
    readonly Dictionary<int, TaskCompletionSource<JsonObject>> waiting = [];
    readonly SemaphoreSlim writing = new(1);
    readonly string program;
    Process? process;
    int lastId;
    bool isClosing;

    /// In the order they were sent, on the thread of the interface.
    public event Action<string, JsonObject>? Event;
    /// It ended by itself.
    public event Action? Exited;

    public EngineClient(string program) => this.program = program;

    public static string DefaultProgram => Path.Combine(AppContext.BaseDirectory, "engine", "collection-engine.exe");

    public void Start()
    {
        var info = new ProcessStartInfo(program)
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
            WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
        };
        var started = Process.Start(info) ?? throw new InvalidOperationException("Il motore non si è avviato.");
        Job.Add(started);
        process = started;
        _ = Task.Run(() => Read(started));
        _ = Task.Run(async () =>
        {
            while (await started.StandardError.ReadLineAsync() is { } line) Log.Write("motore: " + line);
        });
    }

    async Task Read(Process from)
    {
        try
        {
            while (await from.StandardOutput.ReadLineAsync() is { } line)
            {
                if (JsonNode.Parse(line) is JsonObject message) queue.TryEnqueue(() => Receive(message));
            }
        }
        catch (Exception e) when (e is IOException or JsonException) { Log.Write(e); }
        queue.TryEnqueue(() => Ended(from));
    }

    void Receive(JsonObject message)
    {
        if (message["event"]?.GetValue<string>() is { } name)
        {
            Event?.Invoke(name, message["params"] as JsonObject ?? []);
            return;
        }
        if (message["id"] is not JsonValue id || !waiting.Remove(id.GetValue<int>(), out var task)) return;
        if (message["error"] is JsonObject error)
        {
            task.SetException(new EngineException(error.Text("code"), error.Text("message")));
            return;
        }
        var result = message["result"] as JsonObject ?? [];
        // Before whoever asked for it goes on: later events may already be in the queue.
        if (result["rev"] is not null) Event?.Invoke("chat.snapshot", result);
        else if (result["rows"] is not null && result["fields"] is not null) Event?.Invoke("git.snapshot", result);
        task.SetResult(result);
    }

    void Ended(Process from)
    {
        if (process != from) return;
        process = null;
        foreach (var task in waiting.Values.ToList()) task.TrySetException(new EngineException("engineEnded", "Il motore dell'app si è chiuso."));
        waiting.Clear();
        if (!isClosing) Exited?.Invoke();
    }

    public async Task<JsonObject> Ask(string method, JsonObject? parameters = null)
    {
        if (isClosing || process is not { } to) throw new EngineException("engineEnded", "Il motore dell'app non è attivo.");
        var id = ++lastId;
        var task = new TaskCompletionSource<JsonObject>(TaskCreationOptions.RunContinuationsAsynchronously);
        waiting[id] = task;
        var line = new JsonObject { ["id"] = id, ["method"] = method, ["params"] = parameters ?? [] }.ToJsonString();
        await writing.WaitAsync();
        try
        {
            await to.StandardInput.WriteAsync(line + "\n");
            await to.StandardInput.FlushAsync();
        }
        catch (Exception e) when (e is IOException or ObjectDisposedException)
        {
            waiting.Remove(id);
            throw new EngineException("engineEnded", "Il motore dell'app si è chiuso.");
        }
        finally { writing.Release(); }
        return await task.Task;
    }

    /// The engine ends its chats when its input closes.
    public async Task Close()
    {
        isClosing = true;
        if (process is not { } ending) return;
        // Not in the middle of a request.
        await writing.WaitAsync();
        try
        {
            ending.StandardInput.Close();
            await ending.WaitForExitAsync(new CancellationTokenSource(TimeSpan.FromSeconds(6)).Token);
        }
        catch (Exception e) when (e is OperationCanceledException or IOException) { Log.Write("Il motore non si è chiuso in tempo"); }
        finally { writing.Release(); }
    }

    /// Whatever happens to this app, Windows ends the engine too.
    static class Job
    {
        static readonly nint handle = Create();

        static nint Create()
        {
            var job = CreateJobObjectW(0, null);
            var limits = new ExtendedLimits { Basic = { LimitFlags = 0x2000 } }; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf<ExtendedLimits>());
            return job;
        }

        public static void Add(Process process)
        {
            if (!AssignProcessToJobObject(handle, process.Handle)) Log.Write("Motore fuori dal gruppo di processi: " + Marshal.GetLastWin32Error());
        }

        [StructLayout(LayoutKind.Sequential)]
        struct BasicLimits
        {
            public long PerProcessTime, PerJobTime;
            public uint LimitFlags;
            public nuint MinimumWorkingSet, MaximumWorkingSet;
            public uint ActiveProcesses;
            public nuint Affinity;
            public uint Priority, Scheduling;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct ExtendedLimits
        {
            public BasicLimits Basic;
            public ulong Reads, Writes, Others, ReadBytes, WriteBytes, OtherBytes;
            public nuint ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
        }

        [DllImport("kernel32.dll", SetLastError = true)] static extern nint CreateJobObjectW(nint security, [MarshalAs(UnmanagedType.LPWStr)] string? name);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(nint job, int kind, ref ExtendedLimits limits, int size);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(nint job, nint process);
    }
}

static class Json
{
    public static string Text(this JsonObject o, string name) => o[name] is JsonValue v && v.TryGetValue(out string? s) ? s : "";
    public static bool Flag(this JsonObject o, string name) => o[name] is JsonValue v && v.TryGetValue(out bool b) && b;
    public static double Number(this JsonObject o, string name) => o[name] is JsonValue v && v.TryGetValue(out double d) ? d : 0;
    public static IEnumerable<JsonObject> List(this JsonObject o, string name) => (o[name] as JsonArray)?.OfType<JsonObject>() ?? [];
    public static IEnumerable<string> Texts(this JsonObject o, string name) => (o[name] as JsonArray)?.Select(n => n?.GetValue<string>() ?? "") ?? [];
    public static JsonArray Array(this IEnumerable<string> list) => new(list.Select(s => (JsonNode?)JsonValue.Create(s)).ToArray());
}
