using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClaudeCollection.Views;

/// The "Nuovo progetto" dialog: creates a folder with a CLAUDE.md, selects it and, if wanted, starts a chat in it.
sealed class NewProjectDialog(MainWindow window)
{
    public async Task Show()
    {
        var store = window.Store;
        var roots = store.Roots.ToList();
        if (roots.Count == 0) { await window.AddRoot(); return; }

        // The base folder of the selected project comes first.
        string? current = null;
        if (store.Selected is { } selected)
        {
            try { current = (await store.Info(selected)).Text("root"); }
            catch (EngineException) { }
        }
        var baseIndex = Math.Max(0, roots.FindIndex(r => Store.Same(r, current)));

        var icon = new FontIcon { Glyph = Icons.NewFolder, FontSize = 22, VerticalAlignment = VerticalAlignment.Top };
        Ui.Themed(icon, "AccentTextFillColorPrimaryBrush", brush => icon.Foreground = brush);
        var explanation = Ui.Text("", 12, secondary: true, wrap: true);
        explanation.Margin = new Thickness(12, 0, 0, 0);
        void Describe(string root)
        {
            var folder = Path.GetFileName(Path.TrimEndingDirectorySeparator(root));
            explanation.Text = $"Verrà creata una cartella con un CLAUDE.md in {(folder == "" ? root : folder)}.";
        }
        Describe(roots[baseIndex]);
        var header = Ui.Columns(Ui.Fit, Ui.Rest);
        header.Children.Add(icon.At(0, 0));
        header.Children.Add(explanation.At(0, 1));

        var name = new TextBox { PlaceholderText = "Nome del progetto" };
        var folderChoice = new ComboBox { Header = "Cartella base", ItemsSource = roots, SelectedIndex = baseIndex, HorizontalAlignment = HorizontalAlignment.Stretch };
        folderChoice.SelectionChanged += (_, _) => { if (folderChoice.SelectedIndex >= 0) Describe(roots[folderChoice.SelectedIndex]); };
        var openChat = new ToggleSwitch { Header = "Avvia subito una chat con Claude", OnContent = "Sì", OffContent = "No", IsOn = true };
        // Shown in the dialog, which stays open: what was typed is kept.
        var problem = Ui.Text("", 12, wrap: true);
        problem.Foreground = Ui.Red();
        problem.Visibility = Visibility.Collapsed;

        var content = Ui.Column(12, header, name);
        if (roots.Count > 1) content.Children.Add(folderChoice);
        content.Children.Add(openChat);
        content.Children.Add(problem);

        var dialog = new ContentDialog
        {
            Title = "Nuovo progetto", Content = content, PrimaryButtonText = "Crea", CloseButtonText = "Annulla",
            DefaultButton = ContentDialogButton.Primary, IsPrimaryButtonEnabled = false,
        };
        name.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = name.Text.Trim() != "";

        string? created = null;
        dialog.PrimaryButtonClick += async (_, e) =>
        {
            // The dialog stays open until the engine has answered; only then does it close.
            var wait = e.GetDeferral();
            problem.Visibility = Visibility.Collapsed;
            try
            {
                var made = await store.Engine.Ask("projects.create", new JsonObject
                {
                    ["name"] = name.Text.Trim(), ["root"] = roots[Math.Max(0, folderChoice.SelectedIndex)],
                });
                created = made.Text("path");
            }
            catch (Exception error)
            {
                e.Cancel = true;
                problem.Text = error.Message;
                problem.Visibility = Visibility.Visible;
            }
            finally { wait.Complete(); }
        };

        if (await window.Dialogs.Show(dialog) != ContentDialogResult.Primary || created is not { } path) return;
        // After the dialog: a chat asks for its destination in another dialog, and Windows shows one at a time.
        await store.Reload();
        store.Select(path);
        if (openChat.IsOn) await window.Launch(path);
    }
}
