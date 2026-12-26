using System.ComponentModel;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using ClaudeCollection.Terminal;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI.ViewManagement;

namespace ClaudeCollection.Views;

/// Claude Code's own interface, for the chats that go on in the terminal. One page draws them all; the programs run here.
sealed partial class TerminalView : Grid
{
    /// `Command` holds the environment, which may contain secrets: never write it anywhere.
    sealed class Session(JsonObject command)
    {
        public JsonObject? Command = command;
        public PseudoConsole? Console;
    }

    readonly MainWindow window;
    readonly Store store;
    readonly UISettings system = new();
    readonly Dictionary<string, Session> sessions = [];
    WebView2? web;
    string? shown;
    bool isReady, isClosing;

    public TerminalView(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        store.TerminalEvent += Received;
        // Without the engine nobody owns them any more.
        store.Engine.Exited += () => { foreach (var chat in sessions.Keys.ToList()) Stop(chat); };
        ActualThemeChanged += (_, _) => SendTheme();
    }

    /// The chat on screen, or null when it is not in the terminal.
    public void Show(string? chat)
    {
        if (chat == shown) return;
        shown = chat;
        Send("show", ("chat", chat));
        if (chat != null) FocusTerminal();
    }

    void FocusTerminal() => DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
    {
        if (shown == null || web == null) return;
        web.Focus(FocusState.Programmatic);
        Send("focus");
    });

    void Received(string name, JsonObject p)
    {
        var chat = p.Text("chat");
        if (name == "chat.terminalStop") { Stop(chat); return; }
        if (isClosing) { _ = Tell(chat, "chat.terminalEnded"); return; }
        sessions[chat] = new Session((JsonObject)p.DeepClone());
        if (web == null) Prepare(); else Send("open", ("chat", chat));
    }

    async void Prepare()
    {
        try
        {
            web = new WebView2 { DefaultBackgroundColor = Microsoft.UI.Colors.Transparent };
            Children.Add(web);
            await web.EnsureCoreWebView2Async(await WebPages.Environment());
            if (isClosing) return;
            WebPages.Open(web.CoreWebView2, "app.local", "terminal.html", FromPage, () =>
            {
                // What was on screen is lost with the page.
                isReady = false;
                foreach (var chat in sessions.Keys.ToList()) Stop(chat);
            });
        }
        catch (Exception e)
        {
            Log.Write(e);
            if (web != null) Children.Remove(web);
            web = null;
            foreach (var chat in sessions.Keys.ToList()) Ended(chat, sessions[chat]);
            await window.Dialogs.Tell("Il terminale non si apre", e.Message);
        }
    }

    void FromPage(JsonObject m)
    {
        var chat = m.Text("chat");
        switch (m.Text("type"))
        {
            case "ready":
                isReady = true;
                SendTheme();
                Send("show", ("chat", shown));
                foreach (var (id, session) in sessions) if (session.Console == null) Send("open", ("chat", id));
                if (shown != null) FocusTerminal();
                return;
            case "copy": Ui.Copy(m.Text("text")); return;
            case "link": window.Dialogs.Run(() => Ui.OpenLink(m.Text("url"))); return;
        }
        if (!sessions.TryGetValue(chat, out var on)) return;
        switch (m.Text("type"))
        {
            case "opened": Begin(chat, on, (int)m.Number("cols"), (int)m.Number("rows")); break;
            case "input": on.Console?.Write(m.Text("data")); break;
            case "resize": on.Console?.Resize((int)m.Number("cols"), (int)m.Number("rows")); break;
            case "ack": on.Console?.Acknowledge((int)m.Number("bytes")); break;
            case "title": _ = Tell(chat, "chat.terminalTitle", ("title", m.Text("title"))); break;
            case "askPaste": Paste(chat); break;
        }
    }

    void Begin(string chat, Session session, int columns, int rows)
    {
        if (session.Command is not { } command) return;
        session.Command = null;
        try
        {
            var console = new PseudoConsole(command.Text("program"), command.Texts("arguments"), command.Text("directory"), Variables(command), columns, rows);
            session.Console = console;
            console.Output += bytes => DispatcherQueue.TryEnqueue(() =>
            {
                if (isReady && sessions.GetValueOrDefault(chat) == session) Send("output", ("chat", chat), ("data", Convert.ToBase64String(bytes)));
                else console.Acknowledge(bytes.Length);
            });
            console.Exited += () => DispatcherQueue.TryEnqueue(() => Ended(chat, session));
            console.Begin();
        }
        catch (Exception e) when (e is Win32Exception or System.Runtime.InteropServices.COMException or ArgumentException)
        {
            Ended(chat, session);
            window.Dialogs.Run(() => window.Dialogs.Tell("Claude Code non si avvia nel terminale", e.Message));
        }
    }

    static Dictionary<string, string> Variables(JsonObject command)
    {
        var all = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var (name, value) in command["environment"] as JsonObject ?? []) if (value is JsonValue v && v.TryGetValue(out string? text)) all[name] = text;
        if (all.Count == 0) foreach (System.Collections.DictionaryEntry v in Environment.GetEnvironmentVariables()) all[(string)v.Key] = (string?)v.Value ?? "";
        // Those of the terminal this app may have been started from would mislead Claude Code.
        foreach (var name in all.Keys.Where(k => k.StartsWith("TERM_PROGRAM", StringComparison.OrdinalIgnoreCase)).Append("WT_SESSION").Append("WT_PROFILE_ID").ToList()) all.Remove(name);
        all["TERM"] = "xterm-256color";
        all["COLORTERM"] = "truecolor";
        return all;
    }

    /// The engine waits for the answer even if there is nothing to stop.
    void Stop(string chat)
    {
        if (!sessions.TryGetValue(chat, out var session)) { _ = Tell(chat, "chat.terminalEnded"); return; }
        if (session.Console is { } console) console.Stop(); else Ended(chat, session);
    }

    void Ended(string chat, Session session)
    {
        if (sessions.GetValueOrDefault(chat) != session) return;
        sessions.Remove(chat);
        Send("close", ("chat", chat));
        _ = Tell(chat, "chat.terminalEnded");
        if (sessions.Count == 0) allEnded?.TrySetResult();
    }

    TaskCompletionSource? allEnded;

    /// Before the engine closes, which waits for them.
    public async Task CloseAll()
    {
        isClosing = true;
        if (sessions.Count == 0) return;
        allEnded = new();
        foreach (var chat in sessions.Keys.ToList()) Stop(chat);
        await Task.WhenAny(allEnded.Task, Task.Delay(4000));
    }

    public void CloseWebPage()
    {
        isReady = false;
        web?.Close();
    }

    async void Paste(string chat)
    {
        try
        {
            var content = Clipboard.GetContent();
            if (content.Contains(StandardDataFormats.Text)) Send("paste", ("chat", chat), ("text", await content.GetTextAsync()));
        }
        catch (Exception e) { Log.Write(e); } // another program may be holding the clipboard
    }

    async Task Tell(string chat, string method, params (string Name, JsonNode? Value)[] values)
    {
        var p = new JsonObject();
        foreach (var (name, value) in values) p[name] = value;
        try { await store.Ask(chat, method, p); }
        catch (EngineException) { } // the chat may have closed meanwhile
    }

    void Send(string type, params (string Name, JsonNode? Value)[] values)
    {
        if (isReady) web?.CoreWebView2?.Send(type, values);
    }

    void SendTheme() => Send("theme", ("dark", ActualTheme == ElementTheme.Dark), ("accent", Ui.Accent(system, ActualTheme)));
}
