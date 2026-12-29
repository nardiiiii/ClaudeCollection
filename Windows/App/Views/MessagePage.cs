using System.Text;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Windows.UI.ViewManagement;

namespace ClaudeCollection.Views;

/// The page that draws messages, for a chat or for an agent. Its content comes from Claude, so it cannot reach the network, navigate or approve anything:
/// it can only ask for the few things listed in `FromPage` and `Asked`.
abstract partial class MessagePage : Grid
{
    const string Files = "https://files.local/", Remote = Files + "remote/", Previews = "https://preview.local/";
    const int LongestPreview = 2_000_000;
    static readonly Dictionary<string, string> imageTypes = new(StringComparer.OrdinalIgnoreCase)
    {
        [".png"] = "image/png", [".jpg"] = "image/jpeg", [".jpeg"] = "image/jpeg", [".gif"] = "image/gif", [".webp"] = "image/webp", [".bmp"] = "image/bmp",
    };

    protected readonly MainWindow window;
    protected readonly Store store;
    readonly WebView2 web = new();
    readonly UISettings system = new();
    /// Pictures named by the messages: the page gets no other file.
    readonly HashSet<string> pictures = new(StringComparer.OrdinalIgnoreCase);
    /// HTML written by Claude, by the name the page chose for it.
    readonly Dictionary<string, string> previews = [];
    readonly DiagramRenderer diagrams;
    bool hasStarted, isClosed;

    protected bool IsReady { get; private set; }

    protected MessagePage(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        diagrams = new DiagramRenderer(window);
        Ui.OnSurface(web);
        Children.Add(web);
        ActualThemeChanged += (_, _) => SendTheme();
        store.Keys.Changed += SendKeys;
        Loaded += (_, _) => { if (!hasStarted) window.Dialogs.Run(Prepare); };
    }

    async Task Prepare()
    {
        hasStarted = true;
        var environment = await WebPages.Environment();
        if (isClosed) return;
        await web.EnsureCoreWebView2Async(environment);
        if (isClosed) return;
        WebPages.Open(web.CoreWebView2, "app.local", "conversation.html", FromPage, () => IsReady = false, Answer,
            address => address.StartsWith(Previews, StringComparison.Ordinal) && previews.ContainsKey(address[Previews.Length..]));
    }

    /// Only the pictures of the messages and the previews.
    CoreWebView2WebResourceResponse? Answer(string address)
    {
        var environment = web.CoreWebView2.Environment;
        if (address.StartsWith(Previews, StringComparison.Ordinal))
        {
            if (!previews.TryGetValue(address[Previews.Length..], out var html)) return null;
            return environment.CreateWebResourceResponse(new MemoryStream(Encoding.UTF8.GetBytes(HtmlPreview.Page(html))).AsRandomAccessStream(), 200, "OK", HtmlPreview.Headers);
        }
        if (address.StartsWith(Remote, StringComparison.Ordinal))
        {
            return RemotePictures.Find(address[Remote.Length..]) is not { } picture ? null
                : environment.CreateWebResourceResponse(new MemoryStream(picture.Data).AsRandomAccessStream(), 200, "OK", $"Content-Type: {picture.Type}\nX-Content-Type-Options: nosniff");
        }
        if (!address.StartsWith(Files, StringComparison.Ordinal)) return null;
        var path = Uri.UnescapeDataString(address[Files.Length..]);
        if (!pictures.Contains(path) || !imageTypes.TryGetValue(Path.GetExtension(path), out var type) || !File.Exists(path)) return null;
        try
        {
            return environment.CreateWebResourceResponse(File.OpenRead(path).AsRandomAccessStream(), 200, "OK", $"Content-Type: {type}\nX-Content-Type-Options: nosniff");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    public void CloseWebPage()
    {
        IsReady = false;
        isClosed = true;
        store.Keys.Changed -= SendKeys;
        diagrams.Close();
        web.Close();
    }

    protected void Forget()
    {
        pictures.Clear();
        previews.Clear();
    }

    protected void Remember(IEnumerable<JsonObject> items)
    {
        foreach (var item in items) pictures.UnionWith(item.Texts("images").Concat(item.Texts("files")));
    }

    protected void Send(string type, params (string Name, JsonNode? Value)[] values)
    {
        if (IsReady) web.CoreWebView2?.Send(type, values);
    }

    void SendTheme() => Send("theme", ("dark", ActualTheme == ElementTheme.Dark), ("accent", Ui.Accent(system, ActualTheme)));

    /// The keys the page must hand over instead of using them.
    void SendKeys() => Send("keys", ("all", new JsonArray([.. Keys.All.Select(s => store.Keys[s.Id]).OfType<KeyCombo>().Append(Keys.AlwaysReload).Select(c => (JsonNode)c.Raw)])));

    /// The page is empty and waits for its content.
    protected abstract void Started();
    /// What only a chat or only an agent can answer.
    protected abstract void Asked(JsonObject m);

    void FromPage(JsonObject m)
    {
        switch (m.Text("type"))
        {
            case "ready":
                IsReady = true;
                SendTheme();
                SendKeys();
                Started();
                break;
            case "link": window.Dialogs.Run(() => OpenLink(m.Text("url"))); break;
            case "filesOver": FilesOver?.Invoke(); break;
            case "localPicture":
                var found = FileInProject(m.Text("url"));
                var isPicture = found != null && imageTypes.ContainsKey(Path.GetExtension(found)) && File.Exists(found);
                if (isPicture) pictures.Add(found!);
                Send("localPicture", ("url", m["url"]), ("path", isPicture ? found : null));
                break;
            case "file": Ui.Reveal(m.Text("path")); break;
            // Only what the messages name: a preview, or a menu that can copy, for nothing else.
            case "filePreview" when pictures.Contains(m.Text("path")): window.Dialogs.Run(() => Attachments.Preview(window, m.Text("path"))); break;
            case "fileMenu" when pictures.Contains(m.Text("path")):
                Attachments.Menu(window, m.Text("path")).ShowAt(web, new Windows.Foundation.Point(m.Number("x"), m.Number("y")));
                break;
            case "key": window.PressKey((int)m.Number("code"), m.Flag("control"), m.Flag("shift")); break;
            case "copy": Ui.Copy(m.Text("text")); break;
            case "tokens": Colour(m); break;
            case "draw": Draw(m); break;
            case "remotePicture": window.Dialogs.Run(() => LoadRemote(m.Text("url"))); break;
            case "preview":
                var isAccepted = m.Text("html").Length <= LongestPreview;
                if (isAccepted) previews[m.Text("key")] = m.Text("html");
                Send("previewReady", ("key", m["key"]), ("refused", !isAccepted));
                break;
            default: Asked(m); break;
        }
    }

    /// Files dragged over the page, which would keep them for itself.
    public event Action? FilesOver;

    /// The folder the paths in the messages start from.
    protected abstract string Folder { get; }

    /// Links to files are paths, often relative to the project and with a line at the end. Null if there is no such file.
    string? LocalFile(string url)
    {
        var raw = url.StartsWith("file:", StringComparison.OrdinalIgnoreCase) && Uri.TryCreate(url, UriKind.Absolute, out var uri) ? uri.LocalPath : Uri.UnescapeDataString(url.Split('#', '?')[0]);
        foreach (var candidate in new[] { raw, LineNumber().Replace(raw, "") })
        {
            // A network path would make Windows sign in to that computer.
            if (candidate == "" || candidate.StartsWith(@"\\") || candidate.StartsWith("//")) continue;
            try
            {
                var path = Path.GetFullPath(candidate.StartsWith('~') ? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) + candidate[1..] : candidate, Folder == "" ? Path.GetTempPath() : Folder);
                if (!path.StartsWith(@"\\") && (File.Exists(path) || Directory.Exists(path))) return path;
            }
            catch (Exception e) when (e is ArgumentException or NotSupportedException or PathTooLongException) { }
        }
        return null;
    }

    /// Only inside the project: the page must not show pictures from the rest of the disk because a message names them.
    string? FileInProject(string url) => LocalFile(url) is { } path && Folder != "" && path.StartsWith(Folder.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase) ? path : null;

    [System.Text.RegularExpressions.GeneratedRegex(@"(:\d+(-\d+)?){1,2}$")] private static partial System.Text.RegularExpressions.Regex LineNumber();

    async Task OpenLink(string url)
    {
        if (Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Scheme is "https" or "http" or "mailto") { await Ui.OpenLink(url); return; }
        if (LocalFile(url) is { } path) Ui.Reveal(path);
        else await window.Dialogs.Tell("File non trovato", $"{url}\n\nPotrebbe essere stato spostato, rinominato o eliminato.");
    }

    /// The question is native, with the whole address: the page alone can never reach the network.
    async Task LoadRemote(string url)
    {
        string? name = null;
        var isAllowed = Uri.TryCreate(url, UriKind.Absolute, out var address) && address.Scheme is "https" or "http"
            && await window.Dialogs.Confirm($"Caricare l'immagine da {address!.Host}?", $"{url}\n\nIl sito saprà che l'hai aperta. Se l'indirizzo contiene testo o dati che non riconosci, annulla.", "Carica");
        if (isAllowed) name = await RemotePictures.Download(address!);
        Send("remotePicture", ("url", url), ("refused", !isAllowed), ("address", name == null ? null : Remote + name));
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

/// HTML written by Claude, alive but closed: an address and an origin of its own, no network, no files, no way back to the app.
static class HtmlPreview
{
    const string Policy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:";

    /// "sandbox" also here, so that the page is closed even if it were opened outside its frame.
    public const string Headers = "Content-Type: text/html; charset=utf-8\nContent-Security-Policy: sandbox allow-scripts; " + Policy
        + "\nX-Content-Type-Options: nosniff\nX-DNS-Prefetch-Control: off\nReferrer-Policy: no-referrer\nCache-Control: no-store";

    /// The page around it only learns how tall it is.
    public static string Page(string html) => "<!doctype html><meta charset=\"utf-8\"><script>addEventListener('load', () => {"
        + "const tell = () => parent.postMessage({ previewHeight: document.body ? document.body.getBoundingClientRect().bottom + 8 : 0 }, '*');"
        + "tell(); if (document.body) new ResizeObserver(tell).observe(document.body); });</script>\n" + html;
}
