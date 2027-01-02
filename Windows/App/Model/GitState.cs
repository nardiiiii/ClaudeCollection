using System.Text.Json.Nodes;
using ClaudeCollection.Engines;

namespace ClaudeCollection.Model;

sealed record GitReference(string Name, string Kind, bool IsCurrent);

/// A step of the graph. `Incoming` and `Outgoing` hold lines as groups of three numbers: column above, column below, color.
sealed record GitRow(string Id, string Subject, string Author, double Date, IReadOnlyList<GitReference> References,
    int Lane, int Color, int Width, int[] Incoming, int[] Outgoing)
{
    public const string Uncommitted = "uncommitted";
    public bool IsUncommitted => Id == Uncommitted;
    /// A stash is not a commit of the branches: its dot is hollow, as the uncommitted one.
    public bool IsStash => References.Any(r => r.Kind == "stash");
    /// What Windows reads aloud.
    public override string ToString() => IsUncommitted ? "Uncommitted changes" : Subject;

    public static GitRow Read(JsonObject o) => new(o.Text("id"), o.Text("subject"), o.Text("author"), o.Number("date"),
        o.List("refs").Select(r => new GitReference(r.Text("name"), r.Text("kind"), r.Flag("isCurrent"))).ToList(),
        (int)o.Number("lane"), (int)o.Number("color"), (int)o.Number("width"), Numbers(o, "incoming"), Numbers(o, "outgoing"));

    static int[] Numbers(JsonObject o, string name) => (o[name] as JsonArray)?.Select(n => n!.GetValue<int>()).ToArray() ?? [];
}

/// What the engine says about the repository of the project on screen: see "Vista Git" in contracts/engine.md.
sealed class GitState
{
    public string? Path { get; private set; }
    public JsonObject Fields { get; private set; } = [];
    public List<GitRow> Rows { get; } = [];
    /// Some fields changed.
    public event Action? Changed;
    /// The rows from this position on changed; those before did not.
    public event Action<int>? RowsChanged;

    public void Reset(string path, JsonObject state)
    {
        Path = path;
        Fields = (JsonObject)state["fields"]!.DeepClone();
        ReplaceRows(0, state);
        Changed?.Invoke();
    }

    public void Receive(string name, JsonObject p)
    {
        // Late news about a project that is no longer on screen.
        if (!Store.Same(p.Text("path"), Path)) return;
        if (name == "git.history") { ReplaceRows((int)p.Number("from"), p); return; }
        foreach (var (key, value) in p["fields"] as JsonObject ?? []) Fields[key] = value?.DeepClone();
        Changed?.Invoke();
    }

    void ReplaceRows(int from, JsonObject p)
    {
        from = Math.Min(from, Rows.Count);
        Rows.RemoveRange(from, Rows.Count - from);
        Rows.AddRange(p.List("rows").Select(GitRow.Read));
        RowsChanged?.Invoke(from);
    }
}
