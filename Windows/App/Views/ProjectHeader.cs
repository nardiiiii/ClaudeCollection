using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using ClaudeCollection.Terminal;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace ClaudeCollection.Views;

/// Name, meta line and actions of the selected project, above its chats, files and Git.
sealed partial class ProjectHeader : Grid
{
    readonly MainWindow window;
    readonly Store store;
    readonly Border tile = new() { Width = 44, Height = 44, CornerRadius = new CornerRadius(11) };
    readonly FontIcon tileIcon = new() { Glyph = Icons.FolderFilled, FontSize = 21 };
    readonly TextBlock name = Ui.Text("", 28, bold: true);
    readonly TextBlock meta = Ui.Text("", 14, secondary: true);
    readonly Button openFolder, openTerminal, openCode, copy, favorite, info, pick;
    readonly TextBlock pathText = new() { FontFamily = new FontFamily("Consolas"), TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
    readonly Button newChat, continueLast;
    readonly DispatcherQueueTimer copied;
    string? path;
    int request;

    public ProjectHeader(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        RowDefinitions.Add(new RowDefinition { Height = Ui.Fit });
        RowDefinitions.Add(new RowDefinition { Height = Ui.Fit });

        Ui.Themed(tile, "AccentTextFillColorPrimaryBrush", brush => tile.Background = Tinted(brush, 0.12));
        Ui.Themed(tileIcon, "AccentTextFillColorPrimaryBrush", brush => tileIcon.Foreground = brush);
        tile.Child = tileIcon;
        tileIcon.HorizontalAlignment = HorizontalAlignment.Center;
        tileIcon.VerticalAlignment = VerticalAlignment.Center;

        openFolder = Ui.IconButton(Icons.Folder, "Mostra in Esplora file", () => { if (path is { } p) Ui.Reveal(p); }, 13);
        openTerminal = Ui.IconButton(Icons.Terminal, "Apri nel terminale", () => { if (path is { } p) ExternalTerminal.OpenFolder(p); }, 13);
        openCode = Ui.IconButton(Icons.Code, "Apri in VS Code", () => { if (path is { } p) Shell.CodeEditor.Open(p); }, 13);
        copy = Ui.IconButton(Icons.Copy, "Copia percorso", CopyPath, 13);
        favorite = Ui.IconButton(Icons.Star, "Aggiungi ai preferiti", ToggleFavorite, 14);
        info = Ui.IconButton(Icons.Info, "Mostra percorso", null, 15);
        info.Flyout = new Flyout
        {
            Content = new StackPanel
            {
                Width = 380, Spacing = 12,
                Children =
                {
                    Ui.Text("Percorso", 16, bold: true),
                    new Border { Background = Ui.Tint(20), CornerRadius = new CornerRadius(8), Padding = new Thickness(10), Child = pathText },
                },
            },
        };
        pick = Ui.IconButton(Icons.List, "Scegli dal selettore di Claude", () => { if (path is { } p) window.Dialogs.Run(() => window.LaunchInTerminal(p, pick: true)); }, 16);

        var folderButtons = Ui.Row(2, openFolder, openTerminal, copy);
        if (Shell.CodeEditor.IsInstalled) folderButtons.Children.Insert(2, openCode);
        var top = Ui.Columns(Ui.Fit, Ui.Rest, Ui.Fit);
        top.ColumnSpacing = 14;
        top.Children.Add(tile.At(0));
        top.Children.Add(Ui.Column(2, name, meta).At(0, 1));
        top.Children.Add(Ui.Row(12, folderButtons, Ui.Row(2, favorite, info)).At(0, 2));
        Children.Add(top.At(0));

        newChat = BigButton(Icons.Add, "Nuova chat", "Nuova chat", accent: true, () => { if (path is { } p) window.Dialogs.Run(() => window.Launch(p)); });
        Ui.Hinted(newChat, store.Keys, "Nuova chat", Keys.NewChat);
        continueLast = BigButton(Icons.Forward, "Continua ultima", "Nessuna chat da continuare", accent: false,
            () => { if (path is { } p) window.Dialogs.Run(() => window.ContinueLast(p)); });
        var actions = Ui.Columns(Ui.Fit, Ui.Fit, Ui.Fit);
        actions.ColumnSpacing = 10;
        actions.Margin = new Thickness(0, 16, 0, 0);
        actions.Children.Add(newChat.At(0, 0));
        actions.Children.Add(continueLast.At(0, 1));
        actions.Children.Add(pick.At(0, 2));
        Children.Add(actions.At(1));

        copied = DispatcherQueue.CreateTimer();
        copied.Interval = TimeSpan.FromSeconds(1.5);
        copied.IsRepeating = false;
        copied.Tick += (_, _) => { copied.Stop(); SetIcon(copy, Icons.Copy, "Copia percorso", store.Keys.Text(Keys.CopyPath)); };

        Ui.Hinted(openFolder, store.Keys, "Mostra in Esplora file", Keys.Reveal);
        Ui.Hinted(copy, store.Keys, "Copia percorso", Keys.CopyPath);
        store.Keys.Changed += ShowFavorite;
        store.RowsChanged += Refresh;
        store.ChatListChanged += Refresh;
    }

    public void Show(string? project)
    {
        var isSame = project != null && Store.Same(project, path);
        path = project;
        Visibility = project == null ? Visibility.Collapsed : Visibility.Visible;
        if (project == null) return;
        pick.Visibility = store.Preferences.Terminal != "app" ? Visibility.Visible : Visibility.Collapsed;
        // Every change of an open chat comes here: the same project is only refreshed, or its line would blink.
        if (isSame) { Refresh(); return; }
        name.Text = Path.GetFileName(project.TrimEnd('\\'));
        meta.Text = "";
        tileIcon.Glyph = Icons.FolderFilled;
        pathText.Text = project;
        continueLast.IsEnabled = false;
        ShowFavorite();
        _ = Load();
    }

    void Refresh()
    {
        if (path == null) return;
        ShowFavorite();
        if (Visibility == Visibility.Visible) _ = Load();
    }

    async Task Load()
    {
        if (path is not { } project) return;
        var mine = ++request;
        try
        {
            var found = await store.Info(project);
            if (mine != request) return;
            ShowInfo(found);
        }
        catch (EngineException) { }
    }

    void ShowInfo(JsonObject found)
    {
        var isContainer = found.Flag("isContainer");
        var count = (int)found.Number("chats");
        var last = found["date"] == null ? (double?)null : found.Number("date");
        if (found.Text("name") is { Length: > 0 } shown) name.Text = shown;
        tileIcon.Glyph = isContainer ? Icons.Container : Icons.FolderFilled;
        meta.Text = Meta(isContainer, count, (int)found.Number("inside"), last);
        continueLast.IsEnabled = count > 0;
        ToolTipService.SetToolTip(continueLast, count == 0 ? "Nessuna chat da continuare" : "Riprende l'ultima chat");
    }

    static string Meta(bool isContainer, int chats, int inside, double? last)
    {
        var text = chats == 0 ? "Nessuna chat" : chats == 1 ? "1 chat" : $"{chats} chat";
        if (isContainer) text = (inside == 1 ? "1 progetto" : $"{inside} progetti") + " · " + text;
        if (last is { } date) text += $" · ultima attività {Ui.Relative(date)}";
        return text;
    }

    void ShowFavorite()
    {
        if (path is not { } project) return;
        var isFavorite = store.IsFavorite(project);
        SetIcon(favorite, isFavorite ? Icons.StarFilled : Icons.Star, isFavorite ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti", store.Keys.Text(Keys.Favorite));
        // Cleared, not null: an icon without a brush would not be drawn.
        if (isFavorite) ((FontIcon)favorite.Content).Foreground = new SolidColorBrush(Colors.Gold);
        else ((FontIcon)favorite.Content).ClearValue(IconElement.ForegroundProperty);
    }

    void ToggleFavorite()
    {
        if (path is { } project) window.Dialogs.Run(() => store.Toggle(store.Preferences.Favorites, project));
    }

    void CopyPath()
    {
        if (path is not { } project) return;
        Ui.Copy(project);
        SetIcon(copy, Icons.Check, "Percorso copiato", store.Keys.Text(Keys.CopyPath));
        copied.Stop();
        copied.Start();
    }

    /// The name is set with the glyph, as a button with only an icon needs.
    static void SetIcon(Button button, string glyph, string name, string? shortcut = null)
    {
        ((FontIcon)button.Content).Glyph = glyph;
        ToolTipService.SetToolTip(button, shortcut == null ? name : $"{name} ({shortcut})");
        AutomationProperties.SetName(button, name);
    }

    /// A large button with an icon, as wide as its text.
    static Button BigButton(string glyph, string text, string tip, bool accent, Action click)
    {
        var content = Ui.Row(8, Ui.Icon(glyph, 16), Ui.Text(text, 15));
        var button = new Button
        {
            Content = content, Padding = new Thickness(20, 8, 20, 8), MinHeight = 40,
        };
        if (accent) button.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        ToolTipService.SetToolTip(button, tip);
        AutomationProperties.SetName(button, text);
        button.Click += (_, _) => click();
        return button;
    }

    static Brush Tinted(Brush brush, double opacity) => brush is SolidColorBrush solid ? new SolidColorBrush(solid.Color) { Opacity = opacity } : brush;
}
