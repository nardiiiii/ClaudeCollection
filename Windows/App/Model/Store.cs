using System.Text.Json.Nodes;
using ClaudeCollection.Engines;

namespace ClaudeCollection.Model;

/// What the interface knows of an open chat. Its messages stay in the engine and in the page that shows them.
sealed class ChatState(string id)
{
    public string Id { get; } = id;
    public JsonObject Fields { get; set; } = [];
    public int Revision { get; set; }
    /// What the user is writing.
    public string Draft { get; set; } = "";
    public List<string> Attachments { get; } = [];
    /// Messages of the user, oldest first, by id.
    public List<(string Id, string Text)> Sent { get; } = [];

    public void Remember(IEnumerable<JsonObject> items)
    {
        foreach (var item in items)
        {
            if (item.Text("kind") == "user" && item.Text("text") != "" && !Sent.Any(s => s.Id == item.Text("id"))) Sent.Add((item.Text("id"), item.Text("text")));
        }
    }

    public void Arrange(List<string> order)
    {
        var place = order.Select((id, i) => (id, i)).ToDictionary(o => o.id, o => o.i);
        Sent.Sort((a, b) => place.GetValueOrDefault(a.Id, int.MaxValue).CompareTo(place.GetValueOrDefault(b.Id, int.MaxValue)));
    }

    public string Path => Fields.Text("path");
    public string Title => Fields.Text("title");
}

/// The state of the app. The rules are in the engine: here there are only the choices of the user and what to show.
sealed class Store
{
    public EngineClient Engine { get; } = new(EngineClient.DefaultProgram);
    public Preferences Preferences { get; } = Preferences.Load();
    public Keys Keys => keys ??= new(Preferences);
    Keys? keys;
    public JsonObject Rows { get; private set; } = [];
    public string Search { get; private set; } = "";
    public string? Selected { get; private set; }
    public bool IsLoading { get; private set; }
    /// Until the first search for projects has finished, well or badly.
    public bool IsStarting { get; private set; } = true;
    public IReadOnlyList<string> MissingRoots { get; private set; } = [];
    public JsonObject Limits { get; private set; } = [];
    public Dictionary<string, ChatState> Chats { get; } = [];
    public GitState Git { get; } = new();
    public IReadOnlyList<JsonObject> OpenChats { get; private set; } = [];
    public int BusyChats => OpenChats.Count(c => c.Flag("isBusy"));

    /// Chat on screen in each project.
    readonly Dictionary<string, string> visible = new(StringComparer.OrdinalIgnoreCase);
    DateTime? restarted;
    int loads;
    bool isChatOnScreen = true;
    int rowsRequest;
    /// Project whose chat is about to open, while Claude Code is looked for.
    public string? Opening { get; private set; }
    public event Action? OpeningChanged;

    public event Action? RowsChanged;
    public event Action? SelectionChanged;
    /// A chat was opened or called back, from anywhere.
    public event Action? ChatShown;
    /// The saved chats of the selected project may have changed.
    public event Action? ChatListChanged;
    /// An event of a chat, already applied to its `ChatState`.
    public event Action<ChatState, string, JsonObject>? ChatEvent;
    /// Claude Code's own interface has to start or stop for a chat.
    public event Action<string, JsonObject>? TerminalEvent;
    public event Action? OpenChatsChanged;
    /// A chat has finished, failed or waits for the user.
    public event Action<JsonObject>? Attention;
    public event Action? LimitsChanged;
    public event Action<string>? Failed;

    public IEnumerable<string> Roots => Preferences.Roots.Where(r => r.Environment == Place.Windows).Select(r => r.Path);
    public ChatState? VisibleChat => Selected is { } path && visible.TryGetValue(path, out var id) ? Chats.GetValueOrDefault(id) : null;

    public async Task Start()
    {
        Engine.Event += Received;
        Engine.Exited += EngineExited;
        try
        {
            Engine.Start();
            await Configure();
        }
        catch (Exception e) { StartFailed(e); throw; }
        await Reload();
    }

    /// An engine that ended is started again by EngineExited, which decides when there is nothing left to wait for.
    void StartFailed(Exception e)
    {
        if (e is not EngineException { Code: "engineEnded" }) StopStarting();
    }

    void StopStarting()
    {
        if (!IsStarting) return;
        IsStarting = false;
        SelectionChanged?.Invoke();
    }

    /// The engine cannot find it by itself on a Windows that is not in English. Read again each time, because the user may travel.
    static string? TimeZone
    {
        get
        {
            TimeZoneInfo.ClearCachedData();
            return TimeZoneInfo.TryConvertWindowsIdToIanaId(TimeZoneInfo.Local.Id, out var name) ? name : null;
        }
    }

    /// Folders whose content the File view neither searches nor follows.
    public IReadOnlyList<string> GeneratedFolders { get; private set; } = [];

    async Task Configure()
    {
        GeneratedFolders = (await Engine.Ask("hello")).Texts("generatedFolders").ToList();
        await Engine.Ask("configure", new JsonObject { ["extraFlags"] = Preferences.ExtraFlags, ["foreground"] = true, ["limits"] = true, ["timeZone"] = TimeZone });
        Limits = await Engine.Ask("limits.state");
        LimitsChanged?.Invoke();
    }

    async void EngineExited()
    {
        Chats.Clear();
        visible.Clear();
        OpenChats = [];
        SelectionChanged?.Invoke();
        OpenChatsChanged?.Invoke();
        // An engine that keeps ending needs the user; one that ends once in a while does not.
        if (restarted is { } last && DateTime.UtcNow - last < TimeSpan.FromMinutes(5)) { StopStarting(); Failed?.Invoke("Il motore dell'app si è chiuso di nuovo. Riavvia ClaudeCollection."); return; }
        restarted = DateTime.UtcNow;
        try
        {
            Engine.Start();
            await Configure();
            await Reload();
            Failed?.Invoke("Il motore dell'app si è chiuso ed è stato riavviato. Le conversazioni sono salvate: puoi riaprirle dall'elenco.");
        }
        catch (Exception e) { Log.Write(e); StopStarting(); Failed?.Invoke("Il motore dell'app non si riavvia. Riavvia ClaudeCollection."); }
    }

    // Projects

    public async Task Reload()
    {
        var hasRoots = Roots.Any();
        loads++;
        IsLoading = true;
        try
        {
            var found = await Engine.Ask("projects.scan", new JsonObject { ["roots"] = Roots.Array() });
            MissingRoots = found.Texts("missingRoots").ToList();
            // A project no longer in the list, because its folder or its root is gone, leaves its place; not while its chat is on screen.
            if (Selected is { } current && VisibleChat == null && !await IsListed(current) && Same(current, Selected) && VisibleChat == null) Selected = null;
            Selected ??= found["latest"]?.GetValue<string>();
        }
        catch (EngineException e) when (e.Code == "cancelled") { return; } // a newer one is on its way
        catch (Exception e) { StartFailed(e); throw; }
        finally { IsLoading = --loads > 0; } // the newer one may still be at work
        try { await RefreshRows(); }
        catch (Exception e) { StartFailed(e); throw; }
        if (hasRoots) IsStarting = false; // without roots the welcome page is shown, and the first folder is still to be searched
        SelectionChanged?.Invoke();
    }

    async Task<bool> IsListed(string path)
    {
        try { await Info(path); return true; }
        catch (EngineException e) when (e.Code == "unknownProject") { return false; }
    }

    public async Task RefreshRows()
    {
        var request = ++rowsRequest;
        var p = Preferences;
        var rows = await Engine.Ask("projects.rows", new JsonObject
        {
            ["search"] = Search, ["sort"] = p.Sort, ["flat"] = p.Flat,
            ["favorites"] = p.Favorites.Select(f => f.Path).Array(), ["collapsed"] = p.Collapsed.Select(f => f.Path).Array(),
        });
        if (request != rowsRequest) return;
        Rows = rows;
        RowsChanged?.Invoke();
    }

    /// The row of a project even when the sidebar does not show it, with `inside`: how many projects a container holds.
    public Task<JsonObject> Info(string path) => Engine.Ask("projects.info", new() { ["path"] = path });

    public Task SetSearch(string text) { Search = text; return RefreshRows(); }

    public void Select(string path)
    {
        if (Same(path, Selected)) return;
        Selected = path;
        SelectionChanged?.Invoke();
        ReportDisplayed();
    }

    public static bool Same(string? a, string? b) => string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
    public bool IsFavorite(string path) => Preferences.Favorites.Any(f => Same(f.Path, path));

    public Task Toggle(List<Place> list, string path)
    {
        if (list.RemoveAll(p => Same(p.Path, path)) == 0) list.Add(Place.Local(path));
        return Changed();
    }

    /// A single root stays open, otherwise one row would be left.
    public Task CollapseAll()
    {
        Preferences.Collapsed = Rows.List("containers").Where(c => !(c.Flag("isRoot") && Preferences.Roots.Count == 1))
            .Select(c => Place.Local(c.Text("path"))).ToList();
        return Changed();
    }

    public Task Changed() { Preferences.Save(); return RefreshRows(); }

    public Task AddRoot(string path)
    {
        if (!Preferences.Roots.Any(r => Same(r.Path, path))) Preferences.Roots.Add(Place.Local(path));
        Preferences.Save();
        if (IsStarting) SelectionChanged?.Invoke(); // the spinner takes the place of the welcome page
        return Reload();
    }

    /// Only stops listing it: nothing on disk changes.
    public Task RemoveRoot(string path)
    {
        Preferences.Roots.RemoveAll(r => Same(r.Path, path));
        Preferences.Save();
        return Reload();
    }

    /// True for a root and for what holds one: the user chose that path in the settings.
    public bool HoldsRoot(string path) => Preferences.Roots.Any(r => Same(r.Path, path) || Views.FileActions.Within(path, r.Path));

    public bool HasOpenChats(string path) => OpenChats.Any(c => Views.FileActions.Within(path, c.Text("path")));

    /// A folder of the sidebar has a new name: what the app remembers by path follows it.
    public Task Renamed(string old, string path)
    {
        string Moved(string p) => Views.FileActions.Within(old, p) ? path + p[old.Length..] : p;
        foreach (var list in new[] { Preferences.Favorites, Preferences.Collapsed })
            for (var i = 0; i < list.Count; i++) list[i] = list[i] with { Path = Moved(list[i].Path) };
        Preferences.Save();
        if (Selected is { } current) Selected = Moved(current);
        return Reload();
    }

    public async Task SetExtraFlags(string flags)
    {
        Preferences.ExtraFlags = flags;
        Preferences.Save();
        await Engine.Ask("configure", new JsonObject { ["extraFlags"] = flags });
    }

    /// The engine keeps the Git state fresh only while its view is on screen.
    public Task ShowGit(string path) => Engine.Ask("git.show", new() { ["path"] = path });

    // Chats

    public async Task OpenChat(string path, string? session, string? title, bool acceptOutdated)
    {
        Opening = path;
        OpeningChanged?.Invoke();
        try
        {
            var result = await Engine.Ask("chat.open", new JsonObject { ["path"] = path, ["session"] = session, ["title"] = title, ["acceptOutdated"] = acceptOutdated });
            Show(path, result.Text("chat"));
        }
        finally
        {
            Opening = null;
            OpeningChanged?.Invoke();
        }
    }

    public async Task ShowOpenChat(string id)
    {
        await Ask(id, "chat.show");
        if (Chats.TryGetValue(id, out var chat)) Show(chat.Path, id);
    }

    void Show(string path, string id)
    {
        visible[path] = id;
        Selected = path;
        ChatShown?.Invoke();
        SelectionChanged?.Invoke();
        RowsChanged?.Invoke();
        ReportDisplayed();
    }

    /// Back to the list: an idle chat closes, one at work goes on.
    public async Task Leave(ChatState chat)
    {
        visible.Remove(chat.Path);
        SelectionChanged?.Invoke();
        ReportDisplayed();
        await Ask(chat.Id, "chat.leave");
    }

    public async Task CloseChat(ChatState chat, bool confirmed)
    {
        await Ask(chat.Id, "chat.close", new JsonObject { ["confirmed"] = confirmed });
        visible.Remove(chat.Path);
        SelectionChanged?.Invoke();
        ReportDisplayed();
    }

    /// Open or only saved.
    public async Task RenameChat(string path, string id, string title)
    {
        await Engine.Ask("chats.rename", new JsonObject { ["path"] = path, ["session"] = id, ["title"] = title });
        if (Same(path, Selected)) ChatListChanged?.Invoke();
    }

    public Task<JsonObject> Ask(string chat, string method, JsonObject? parameters = null)
    {
        parameters ??= [];
        parameters["chat"] = chat;
        return Engine.Ask(method, parameters);
    }

    public async void SetForeground(bool isInFront)
    {
        try
        {
            await Engine.Ask("configure", new JsonObject { ["foreground"] = isInFront, ["timeZone"] = TimeZone });
            if (isInFront) await Reload();
        }
        catch (EngineException) { }
    }

    /// False while another tab covers the chat.
    public void SetChatOnScreen(bool value)
    {
        if (value == isChatOnScreen) return;
        isChatOnScreen = value;
        ReportDisplayed();
    }

    async void ReportDisplayed()
    {
        try { await Engine.Ask("configure", new JsonObject { ["displayedChat"] = isChatOnScreen ? VisibleChat?.Id : null }); }
        catch (EngineException) { }
    }

    void Received(string name, JsonObject p)
    {
        switch (name)
        {
            case "chat.snapshot":
                var id = p.Text("chat");
                if (!Chats.TryGetValue(id, out var chat)) Chats[id] = chat = new ChatState(id);
                chat.Fields = (JsonObject)p["fields"]!.DeepClone();
                chat.Revision = (int)p.Number("rev");
                chat.Sent.Clear(); // the snapshot has them all, older ones included, in order
                chat.Remember(p.List("items"));
                ChatEvent?.Invoke(chat, name, p);
                break;
            case "chat.changed" or "chat.items" or "chat.text":
                if (!Chats.TryGetValue(p.Text("chat"), out var changed)) return;
                var revision = (int)p.Number("rev");
                if (revision <= changed.Revision) return;
                if (revision != changed.Revision + 1) { _ = Resynchronize(changed.Id); return; }
                changed.Revision = revision;
                changed.Remember(p.List("set"));
                // Older messages arrive last but come first.
                if (p["order"] is JsonArray) changed.Arrange(p.Texts("order").ToList());
                if (p["fields"] is JsonObject fields) foreach (var (key, value) in fields) changed.Fields[key] = value?.DeepClone();
                ChatEvent?.Invoke(changed, name, p);
                break;
            case "chats.changed":
                OpenChats = p.List("open").ToList();
                var open = OpenChats.Select(c => c.Text("id")).ToHashSet();
                foreach (var gone in Chats.Keys.Where(k => !open.Contains(k)).ToList()) Chats.Remove(gone);
                OpenChatsChanged?.Invoke();
                _ = Quietly(RefreshRows);
                break;
            case "chat.terminal" or "chat.terminalStop": TerminalEvent?.Invoke(name, p); break;
            case "chat.attention":
                if (p.Text("kind") != "needsAnswer" && Same(p.Text("path"), Selected)) ChatListChanged?.Invoke();
                Attention?.Invoke(p);
                break;
            case "git.snapshot": Git.Reset(p.Text("path"), p); break;
            case "git.changed" or "git.history": Git.Receive(name, p); break;
            case "limits.changed":
                Limits = p;
                LimitsChanged?.Invoke();
                break;
        }
    }

    Task Resynchronize(string id) => Quietly(() => Ask(id, "chat.snapshot"));

    static async Task Quietly(Func<Task> work)
    {
        try { await work(); }
        catch (EngineException e) { Log.Write(e.Code); }
    }
}
