using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace ClaudeCollection.Views;

/// What an agent or a command in the background is doing.
sealed class BackgroundDetail(MainWindow window, string chat, string item, bool isAgent)
{
    readonly TextBlock text = new() { TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, FontSize = 13 };

    public async Task Show()
    {
        if (!isAgent) text.FontFamily = new FontFamily("Cascadia Mono, Consolas");
        text.Text = "Carico…";
        var dialog = new ContentDialog
        {
            Title = isAgent ? "Agente" : "Comando in background", CloseButtonText = "Chiudi",
            Content = new ScrollViewer { Content = text, MaxHeight = 480, MinWidth = 480, Padding = new Thickness(0, 0, 16, 0) },
        };
        if (!isAgent && IsRunning) dialog.PrimaryButtonText = "Interrompi il comando";
        var timer = window.DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(2);
        timer.Tick += async (_, _) => { if (IsRunning) await Load(); };
        await Load();
        timer.Start();
        var result = await window.Dialogs.Show(dialog);
        timer.Stop();
        if (result == ContentDialogResult.Primary) await window.Store.Ask(chat, "chat.stopTask", new() { ["item"] = item });
    }

    bool IsRunning => window.Store.Chats.GetValueOrDefault(chat)?.Fields.List("tasks").Any(t => t.Text("id") == item && t.Text("outcome") == "running") ?? false;

    async Task Load()
    {
        try
        {
            var o = new JsonObject { ["item"] = item };
            var found = await window.Store.Ask(chat, isAgent ? "chat.agent" : "chat.shellOutput", o);
            var shown = isAgent ? Agent(found) : found.Text("text");
            text.Text = shown != "" ? shown : found.Flag("missing") || isAgent && !found.Flag("found") ? "Il contenuto non è più disponibile." : "Ancora nessun contenuto.";
        }
        catch (EngineException e) { text.Text = e.Message; }
    }

    static string Agent(JsonObject found) => string.Join("\n\n", found.List("items").Select(i => i.Text("kind") switch
    {
        "tool" => $"• {i.Text("title")} {i.Text("summary")}",
        "user" => "Richiesta: " + i.Text("text"),
        _ => i.Text("text"),
    }).Where(t => t != ""));
}
