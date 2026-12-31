using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClaudeCollection.Views;

/// Asks for the new name of a chat, open or only saved, and gives it.
static class ChatRename
{
    public static MenuFlyoutItem Item(MainWindow window, string path, string id, Func<string> title) =>
        Ui.Item("Rinomina chat…", () => window.Dialogs.Run(() => Ask(window, path, id, title())), Icons.Rename);

    public static async Task Ask(MainWindow window, string path, string id, string title)
    {
        title = OpenChatsPanel.TitleOf(title);
        var box = new TextBox { Text = title, MinWidth = 320, MaxLength = 200 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, "Nome della chat");
        box.Loaded += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectAll(); };
        var dialog = new ContentDialog
        {
            Title = "Rinomina chat", PrimaryButtonText = "Rinomina", CloseButtonText = "Annulla", DefaultButton = ContentDialogButton.Primary,
            Content = Ui.Column(8, Ui.Text("Il nuovo nome si vede anche in Claude Code nel terminale.", wrap: true), box),
        };
        if (await window.Dialogs.Show(dialog) != ContentDialogResult.Primary) return;
        var name = box.Text.Trim();
        if (name != "" && name != title) await window.Store.RenameChat(path, id, name);
    }
}
