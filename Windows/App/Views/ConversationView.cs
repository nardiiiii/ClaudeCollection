using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml.Controls;

namespace ClaudeCollection.Views;

/// The messages of the chat on screen.
sealed partial class ConversationView : MessagePage
{
    ChatState? chat;
    readonly Dictionary<string, TaskCompletionSource<JsonObject?>> wardrobes = [];

    /// How much Clawd and his minis take of the right end of the row above the message box; 0 without him.
    public event Action<double>? ClawdResized;
    /// A picture or a preview fills the page, and nothing may stay over it.
    public event Action<bool>? Covered;

    public ConversationView(MainWindow window) : base(window)
    {
        store.ChatEvent += Forward;
        store.RowsChanged += SendClawd; // after every change of the preferences
    }

    void SendClawd() => Send("clawd", ("isShown", store.Preferences.ShowsClawd), ("outfit", store.Preferences.ClawdOutfit));

    /// The page knows what there is to wear and draws it. Null if it does not answer.
    async Task<JsonObject?> AskWardrobe(JsonObject view)
    {
        var key = Guid.NewGuid().ToString();
        var answer = wardrobes[key] = new TaskCompletionSource<JsonObject?>();
        Send("clawdWardrobe", ("key", key), ("view", view));
        await Task.WhenAny(answer.Task, Task.Delay(TimeSpan.FromSeconds(5)));
        wardrobes.Remove(key);
        return answer.Task.IsCompleted ? answer.Task.Result : null;
    }

    protected override string Folder => chat?.Path ?? "";

    public void Show(ChatState? shown)
    {
        if (chat?.Id == shown?.Id) return;
        chat = shown;
        Forget();
        Started();
    }

    /// As on the Mac, who sends a message sees it, wherever the view was.
    public void GoToBottom(ChatState from)
    {
        if (from.Id == chat?.Id) Send("toBottom");
    }

    /// The answer comes back as a "chat.snapshot" event, in order with the others.
    protected override void Started()
    {
        SendClawd();
        if (IsReady && chat is { } shown) window.Dialogs.Run(() => store.Ask(shown.Id, "chat.snapshot"));
    }

    void Forward(ChatState from, string name, JsonObject p)
    {
        if (!IsReady || from.Id != chat?.Id) return;
        switch (name)
        {
            case "chat.snapshot":
                Remember(p.List("items"));
                Send("snapshot", ("chat", from.Id), ("fields", p["fields"]), ("items", p["items"]));
                break;
            case "chat.items":
                Remember(p.List("set"));
                Send("items", ("set", p["set"]), ("removed", p["removed"]), ("order", p["order"]));
                break;
            case "chat.text": Send("text", ("id", p["id"]), ("text", p["text"])); break;
            case "chat.changed": Send("fields", ("fields", p["fields"])); break;
        }
    }

    protected override void Asked(JsonObject m)
    {
        if (chat is not { } shown) return;
        switch (m.Text("type"))
        {
            case "clawdSpace": ClawdResized?.Invoke(Math.Max(0, m.Number("width"))); break;
            case "covered": Covered?.Invoke(m.Flag("isCovered")); break;
            case "clawdMenu":
                var menu = new MenuFlyout();
                menu.Items.Add(Ui.Item("Guardaroba…", () => window.Dialogs.Run(() => new ClawdWardrobe(window, AskWardrobe).Show())));
                menu.Items.Add(Ui.Item("Nascondi Clawd", () => window.Dialogs.Run(() => { store.Preferences.ShowsClawd = false; return store.Changed(); })));
                menu.ShowAt(this, new Windows.Foundation.Point(m.Number("x"), m.Number("y")));
                break;
            case "clawdWardrobe":
                if (wardrobes.TryGetValue(m.Text("key"), out var waiting)) waiting.TrySetResult(m["shown"] as JsonObject);
                break;
            // The page says "Esc per interrompere", and with the focus there the message box does not see the key.
            case "escape" when shown.Fields.Text("state") == "working" && shown.Fields.Flag("canInterrupt"):
                window.Dialogs.Run(() => store.Ask(shown.Id, "chat.interrupt"));
                break;
            case "loadOlder": window.Dialogs.Run(() => store.Ask(shown.Id, "chat.loadOlder")); break;
            case "action": window.Dialogs.Run(() => Perform(shown, m.Text("action"))); break;
            case "background": window.Dialogs.Run(() => window.ShowBackground(shown.Id, m.Text("id"), m.Text("kind") == "agent")); break;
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
            case "openSettings": await window.ShowSettings("claude"); break;
        }
    }
}
