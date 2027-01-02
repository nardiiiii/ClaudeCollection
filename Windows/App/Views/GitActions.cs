using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Terminal;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace ClaudeCollection.Views;

/// The menus and the forms of the Git view. The engine says what each item does and what a form asks: this only draws them and sends the answers back.
sealed class GitActions(MainWindow window)
{
    /// Asks the engine for the menu of a step, a file, the operation in progress (`{operation: true}`) or the repository (`{}`), and shows it at `at`.
    /// `first` go before the items of the engine, with a separator between them.
    public async Task ShowMenu(FrameworkElement at, Windows.Foundation.Point? point, JsonObject target, params MenuFlyoutItemBase[] first)
    {
        var items = (await window.Store.Engine.Ask("git.menu", target)).List("items").ToList();
        if (items.Count == 0 && first.Length == 0) return;
        var menu = new MenuFlyout();
        foreach (var item in first) menu.Items.Add(item);
        if (first.Length > 0 && items.Count > 0) menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var item in items) Add(menu.Items, item);
        menu.ShowAt(at, new FlyoutShowOptions { Position = point });
    }

    void Add(IList<MenuFlyoutItemBase> into, JsonObject item)
    {
        var glyph = Icons.ForMenu(item.Text("symbol"));
        var destructive = item.Flag("isDestructive");
        switch (item.Text("kind"))
        {
            case "divider":
                into.Add(new MenuFlyoutSeparator());
                break;
            case "submenu":
                var sub = new MenuFlyoutSubItem { Text = item.Text("title") };
                if (glyph != null) sub.Icon = Ui.Icon(glyph);
                if (destructive) sub.Foreground = Ui.Red();
                foreach (var child in item.List("items")) Add(sub.Items, child);
                into.Add(sub);
                break;
            case "action":
                // Its own copy: the node of the menu has one parent only.
                if (item["action"] is not JsonObject action) break;
                var entry = new MenuFlyoutItem { Text = item.Text("title") };
                if (glyph != null) entry.Icon = Ui.Icon(glyph);
                if (destructive) entry.Foreground = Ui.Red();
                var copy = (JsonObject)action.DeepClone();
                entry.Click += (_, _) => Run(copy);
                into.Add(entry);
                break;
        }
    }

    /// Asks the form of an action, performs it once the form is closed, then does what its outcome says.
    public void Run(JsonObject action) => window.Dialogs.Run(() => Perform(action));

    async Task Perform(JsonObject action)
    {
        var begun = await window.Store.Engine.Ask("git.begin", new() { ["action"] = action.DeepClone() });
        if (begun["outcome"] is JsonObject outcome) { await Finish(outcome); return; }
        if (begun["form"] is not JsonObject form) return;
        // The form is closed before the action starts: nothing is asked while it runs.
        if (await Fill(form) is not { } values) return;
        var done = await window.Store.Engine.Ask("git.perform", new() { ["action"] = action.DeepClone(), ["values"] = values, ["head"] = form["head"]?.DeepClone() });
        if (done["outcome"] is JsonObject performed) await Finish(performed);
    }

    /// Shows the form; null if the user cancels. The values are the text of each field, by its id.
    async Task<JsonObject?> Fill(JsonObject form)
    {
        var destructive = form.Flag("isDestructive");
        var column = Ui.Column(12);
        if (form.Text("text") is { Length: > 0 } text) column.Children.Add(Ui.Text(text, wrap: true));
        var readers = new List<(string Id, Func<string> Read)>();
        var required = new List<TextBox>();
        var dialog = new ContentDialog
        {
            Title = form.Text("title"), PrimaryButtonText = form.Text("confirm"), CloseButtonText = "Annulla",
            DefaultButton = destructive ? ContentDialogButton.Close : ContentDialogButton.Primary,
        };
        // Nothing can be confirmed while a required text is blank.
        void Validate() => dialog.IsPrimaryButtonEnabled = required.All(box => box.Text.Trim() != "");

        foreach (var field in form.List("fields"))
        {
            var id = field.Text("id");
            var label = field.Text("label");
            var hint = field.Text("hint");
            switch (field.Text("kind"))
            {
                case "toggle":
                {
                    var check = new CheckBox { Content = Ui.Text(label, wrap: true), IsChecked = field.Text("value") == "true" };
                    readers.Add((id, () => check.IsChecked == true ? "true" : "false"));
                    column.Children.Add(check);
                    if (hint != "") column.Children.Add(Ui.Text(hint, 12, secondary: true, wrap: true));
                    break;
                }
                case "choice":
                {
                    var options = field.List("options").ToList();
                    var combo = new ComboBox
                    {
                        Header = label, HorizontalAlignment = HorizontalAlignment.Stretch,
                        ItemsSource = options.Select(o => o.Text("label")).ToList(),
                        SelectedIndex = Math.Max(options.FindIndex(o => o.Text("value") == field.Text("value")), 0),
                    };
                    readers.Add((id, () => options.ElementAtOrDefault(combo.SelectedIndex)?.Text("value") ?? ""));
                    column.Children.Add(combo);
                    if (hint != "") column.Children.Add(Ui.Text(hint, 12, secondary: true, wrap: true));
                    break;
                }
                default:
                {
                    var box = new TextBox { Header = label, PlaceholderText = hint, Text = field.Text("value") };
                    readers.Add((id, () => box.Text));
                    if (field.Flag("isRequired"))
                    {
                        required.Add(box);
                        box.TextChanged += (_, _) => Validate();
                    }
                    column.Children.Add(box);
                    break;
                }
            }
        }
        Validate();
        dialog.Content = new ScrollViewer { Content = column, MinWidth = 360 };
        if (await window.Dialogs.Show(dialog) != ContentDialogResult.Primary) return null;
        var values = new JsonObject();
        foreach (var (id, read) in readers) values[id] = read();
        return values;
    }

    /// What an outcome asks the window to do.
    async Task Finish(JsonObject outcome)
    {
        switch (outcome.Text("kind"))
        {
            case "copy": Ui.Copy(outcome.Text("text")); break;
            case "open": await Ui.OpenLink(outcome.Text("url")); break;
            case "reveal": Ui.Reveal(outcome.Text("path")); break;
            case "message": await window.Dialogs.Tell(outcome.Text("title"), outcome.Text("text")); break;
            case "terminal": ExternalTerminal.Open(outcome); break;
        }
    }
}
