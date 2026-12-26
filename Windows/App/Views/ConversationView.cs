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
    const string Origin = "https://app.local/", Page = Origin + "conversation.html", Files = "https://files.local/";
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
    CoreWebView2Environment? environment;
    ChatState? chat;
    bool isReady;

    public ConversationView(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        Children.Add(web);
        store.ChatEvent += Forward;
        ActualThemeChanged += (_, _) => SendTheme();
        Loaded += (_, _) => { if (environment == null) window.Dialogs.Run(Prepare); };
    }

    async Task Prepare()
    {
        var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ClaudeCollection", "WebView2");
        environment = await CoreWebView2Environment.CreateWithOptionsAsync("", data, new CoreWebView2EnvironmentOptions());
        await web.EnsureCoreWebView2Async(environment);
        var core = web.CoreWebView2;
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.AreHostObjectsAllowed = false;
        core.Settings.AreBrowserAcceleratorKeysEnabled = false;
        core.Settings.AreDefaultScriptDialogsEnabled = false;
        core.Settings.IsStatusBarEnabled = false;
        core.Settings.IsPasswordAutosaveEnabled = false;
        core.Settings.IsGeneralAutofillEnabled = false;
        core.SetVirtualHostNameToFolderMapping("app.local", Path.Combine(AppContext.BaseDirectory, "Web"), CoreWebView2HostResourceAccessKind.Deny);
        core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += Serve;
        core.NavigationStarting += (_, e) => e.Cancel = e.Uri != Page; // links in the messages must not replace the page
        core.FrameNavigationStarting += (_, e) => e.Cancel = true;
        core.NewWindowRequested += (_, e) => e.Handled = true;
        core.DownloadStarting += (_, e) => e.Cancel = true;
        core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
        core.WebMessageReceived += (_, e) => { if (e.Source == Page) Received(e.WebMessageAsJson); };
        core.ProcessFailed += (_, e) =>
        {
            Log.Write("Pagina della conversazione: " + e.ProcessFailedKind);
            if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessExited) { isReady = false; core.Reload(); }
        };
        core.Navigate(Page);
    }

    /// Everything that is not the page itself or a picture of the conversation is refused.
    void Serve(CoreWebView2 sender, CoreWebView2WebResourceRequestedEventArgs e)
    {
        if (e.Request.Uri.StartsWith(Origin, StringComparison.Ordinal)) return;
        if (e.Request.Uri.StartsWith(Files, StringComparison.Ordinal))
        {
            var path = Uri.UnescapeDataString(e.Request.Uri[Files.Length..]);
            if (pictures.Contains(path) && imageTypes.TryGetValue(Path.GetExtension(path), out var type) && File.Exists(path))
            {
                try
                {
                    e.Response = environment!.CreateWebResourceResponse(File.OpenRead(path).AsRandomAccessStream(), 200, "OK", $"Content-Type: {type}\nX-Content-Type-Options: nosniff");
                    return;
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
        e.Response = environment!.CreateWebResourceResponse(null, 403, "Forbidden", "");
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
        var message = new JsonObject { ["type"] = type };
        foreach (var (name, value) in values) message[name] = value?.DeepClone();
        web.CoreWebView2?.PostWebMessageAsJson(message.ToJsonString());
    }

    void SendTheme()
    {
        if (!isReady) return;
        var accent = system.GetColorValue(ActualTheme == ElementTheme.Dark ? UIColorType.AccentLight2 : UIColorType.AccentDark1);
        Send("theme", ("dark", ActualTheme == ElementTheme.Dark), ("accent", $"#{accent.R:x2}{accent.G:x2}{accent.B:x2}"));
    }

    void Received(string json)
    {
        if (JsonNode.Parse(json) is not JsonObject m) return;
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
        }
    }

    async Task Perform(ChatState shown, string action)
    {
        switch (action)
        {
            case "retry" or "reopen": await store.Ask(shown.Id, "chat.perform", new() { ["action"] = action }); break;
            case "login":
                await window.LaunchInTerminal(shown.Path);
                await window.Dialogs.Tell("Accedi nel terminale", "Si è aperto Claude Code: scrivi /login e completa l'accesso, poi torna qui e invia di nuovo il messaggio.");
                break;
            case "openSettings": await window.ShowSettings(); break;
        }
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
