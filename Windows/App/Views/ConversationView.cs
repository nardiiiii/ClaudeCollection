using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Windows.UI.ViewManagement;

namespace ClaudeCollection.Views;

/// The page that draws the messages. Its content comes from Claude, so it cannot reach the network, navigate or approve anything:
/// it can only ask for the few things listed in `Received`.
sealed partial class ConversationView : Grid
{
    const string Files = "https://files.local/";
    static readonly Dictionary<string, string> imageTypes = new(StringComparer.OrdinalIgnoreCase)
    {
        [".png"] = "image/png", [".jpg"] = "image/jpeg", [".jpeg"] = "image/jpeg", [".gif"] = "image/gif", [".webp"] = "image/webp", [".bmp"] = "image/bmp",
    };

    readonly MainWindow window;
    readonly Store store;
    readonly WebView2 web = new() { DefaultBackgroundColor = Microsoft.UI.Colors.Transparent };
    readonly UISettings system = new();
    /// Pictures named by the conversation: the page gets no other file.
    readonly HashSet<string> pictures = new(StringComparer.OrdinalIgnoreCase);
    readonly DiagramRenderer diagrams;
    ChatState? chat;
    bool isReady, hasStarted;

    public ConversationView(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        diagrams = new DiagramRenderer(window);
        Children.Add(web);
        store.ChatEvent += Forward;
        ActualThemeChanged += (_, _) => SendTheme();
        Loaded += (_, _) => { if (!hasStarted) window.Dialogs.Run(Prepare); };
    }

    async Task Prepare()
    {
        hasStarted = true;
        await web.EnsureCoreWebView2Async(await WebPages.Environment());
        WebPages.Open(web.CoreWebView2, "app.local", "conversation.html", Received, () => isReady = false, Picture);
    }

    /// Only the pictures of the conversation.
    CoreWebView2WebResourceResponse? Picture(string address)
    {
        if (!address.StartsWith(Files, StringComparison.Ordinal)) return null;
        var path = Uri.UnescapeDataString(address[Files.Length..]);
        if (!pictures.Contains(path) || !imageTypes.TryGetValue(Path.GetExtension(path), out var type) || !File.Exists(path)) return null;
        try
        {
            return web.CoreWebView2.Environment.CreateWebResourceResponse(File.OpenRead(path).AsRandomAccessStream(), 200, "OK", $"Content-Type: {type}\nX-Content-Type-Options: nosniff");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    public void Show(ChatState? shown)
    {
        if (chat?.Id == shown?.Id) return;
        chat = shown;
        pictures.Clear();
        Refresh();
    }

    public void CloseWebPage()
    {
        isReady = false;
        diagrams.Close();
        web.Close();
    }

    void Refresh()
    {
        // The answer comes back as a "chat.snapshot" event, in order with the others.
        if (isReady && chat is { } shown) window.Dialogs.Run(() => store.Ask(shown.Id, "chat.snapshot"));
    }

    void Forward(ChatState from, string name, JsonObject p)
    {
        if (!isReady || from.Id != chat?.Id) return;
        switch (name)
        {
            case "chat.snapshot":
                Remember(p.List("items"));
                Send("snapshot", ("fields", p["fields"]), ("items", p["items"]));
                break;
            case "chat.items":
                Remember(p.List("set"));
                Send("items", ("set", p["set"]), ("removed", p["removed"]), ("order", p["order"]));
                break;
            case "chat.text": Send("text", ("id", p["id"]), ("text", p["text"])); break;
            case "chat.changed": Send("fields", ("fields", p["fields"])); break;
        }
    }

    void Remember(IEnumerable<JsonObject> items)
    {
        foreach (var item in items) pictures.UnionWith(item.Texts("images").Concat(item.Texts("files")));
    }

    void Send(string type, params (string Name, JsonNode? Value)[] values)
    {
        if (isReady) web.CoreWebView2?.Send(type, values);
    }

    void SendTheme()
    {
        Send("theme", ("dark", ActualTheme == ElementTheme.Dark), ("accent", Ui.Accent(system, ActualTheme)));
    }

    void Received(JsonObject m)
    {
        if (m.Text("type") == "ready")
        {
            isReady = true;
            SendTheme();
            Refresh();
            return;
        }
        if (chat is not { } shown) return;
        switch (m.Text("type"))
        {
            case "loadOlder": window.Dialogs.Run(() => store.Ask(shown.Id, "chat.loadOlder")); break;
            case "link": window.Dialogs.Run(() => Ui.OpenLink(m.Text("url"))); break;
            case "file": Ui.Reveal(m.Text("path")); break;
            case "copy": Ui.Copy(m.Text("text")); break;
            case "action": window.Dialogs.Run(() => Perform(shown, m.Text("action"))); break;
            case "background": window.Dialogs.Run(() => new BackgroundDetail(window, shown.Id, m.Text("id"), m.Text("kind") == "agent").Show()); break;
            case "tokens": Colour(m); break;
            case "draw": Draw(m); break;
        }
    }

    async Task Perform(ChatState shown, string action)
    {
        switch (action)
        {
            case "retry" or "reopen": await store.Ask(shown.Id, "chat.perform", new() { ["action"] = action }); break;
            case "login":
                await store.Ask(shown.Id, "chat.perform", new() { ["action"] = action });
                await window.Dialogs.Tell("Accedi nel terminale", "Si è aperto Claude Code: scrivi /login e completa l'accesso, poi premi \"Torna alla chat\" e invia di nuovo il messaggio.");
                break;
            case "openSettings": await window.ShowSettings(); break;
        }
    }

    async void Draw(JsonObject m)
    {
        var svg = await diagrams.Draw(m.Text("source"), m.Flag("dark"));
        Send("drawing", ("key", m["key"]), ("svg", svg));
    }

    async void Colour(JsonObject m)
    {
        try
        {
            var o = new JsonObject { ["text"] = m.Text("text") };
            foreach (var name in new[] { "language", "path" }) if (m.Text(name) != "") o[name] = m.Text(name);
            var found = await store.Engine.Ask("code.tokens", o);
            Send("tokens", ("key", m["key"]), ("tokens", found["tokens"]));
        }
        catch (EngineException) { } // the code stays without colours
    }
}
