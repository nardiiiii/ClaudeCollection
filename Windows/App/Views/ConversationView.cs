using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;

namespace ClaudeCollection.Views;

/// The messages of the chat on screen.
sealed partial class ConversationView : MessagePage
{
    ChatState? chat;

    public ConversationView(MainWindow window) : base(window) => store.ChatEvent += Forward;

    protected override string Folder => chat?.Path ?? "";

    public void Show(ChatState? shown)
    {
        if (chat?.Id == shown?.Id) return;
        chat = shown;
        Forget();
        Started();
    }

    /// The answer comes back as a "chat.snapshot" event, in order with the others.
    protected override void Started()
    {
        if (IsReady && chat is { } shown) window.Dialogs.Run(() => store.Ask(shown.Id, "chat.snapshot"));
    }

    void Forward(ChatState from, string name, JsonObject p)
    {
        if (!IsReady || from.Id != chat?.Id) return;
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

    protected override void Asked(JsonObject m)
    {
        if (chat is not { } shown) return;
        switch (m.Text("type"))
        {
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
            case "openSettings": await window.ShowSettings(); break;
        }
    }
}
