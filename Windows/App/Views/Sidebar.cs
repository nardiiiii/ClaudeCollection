using System.Collections.ObjectModel;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Markup;

namespace ClaudeCollection.Views;

/// The folders, already in order: the engine decides levels, order and what a search finds.
sealed partial class Sidebar : Grid
{
    /// Date is the last chat's time in milliseconds, kept raw: the words for it are made when the row is drawn.
    /// Location is null in the tree (where the indentation shows it) and a string in flat lists.
    sealed record Row(string Path, string Name, string? Location, int Chats, int Depth, bool? Expanded, string Activity, bool Favorite, bool Selectable,
        bool IsContainer, double? Date, bool IsHeader = false, string Chat = "", string Status = "", bool IsLast = false)
    {
        /// An open chat, under the folder of `Path`.
        public bool IsChat => Chat != "";
        /// What Windows reads aloud.
        public override string ToString() => IsChat ? $"{OpenChatsPanel.TitleOf(Name)}, {OpenChatsPanel.Words(Status)}" : Name;
    }

    readonly MainWindow window;
    readonly Store store;
    readonly ObservableCollection<Row> rows = [];
    readonly ListView list;
    readonly StackPanel empty = new() { Spacing = 12, Margin = new Thickness(20), VerticalAlignment = VerticalAlignment.Center };
    readonly AutoSuggestBox search = new() { PlaceholderText = "Cerca", QueryIcon = new SymbolIcon(Symbol.Find) };
    bool isUpdating;

    public Sidebar(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        foreach (var height in new[] { Ui.Fit, Ui.Rest, Ui.Fit }) RowDefinitions.Add(new RowDefinition { Height = height });

        search.TextChanged += (_, _) => window.Dialogs.Run(() => store.SetSearch(search.Text));
        // Settings stays here: Windows has no menu bar with that command.
        var tools = Ui.Row(2,
            ListOptions(),
            Ui.Hinted(Ui.IconButton(Icons.NewFolder, "Nuovo progetto", () => window.Dialogs.Run(window.NewProject)), store.Keys, "Nuovo progetto", Keys.NewProject),
            Ui.Hinted(Ui.IconButton(Icons.Settings, "Impostazioni", () => window.Dialogs.Run(window.ShowSettings)), store.Keys, "Impostazioni", Keys.Settings));
        tools.HorizontalAlignment = HorizontalAlignment.Right;
        var top = Ui.Column(6, tools, new LimitsPanel(window), search);
        top.Margin = new Thickness(12, 4, 12, 4);
        Children.Add(top);

        list = new ListView
        {
            ItemsSource = rows, SelectionMode = ListViewSelectionMode.Single, IsItemClickEnabled = true,
            // Only the visible rows are built: there can be thousands.
            ItemTemplate = (DataTemplate)XamlReader.Load("<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid/></DataTemplate>"),
        };
        list.ContainerContentChanging += Fill;
        // A container of a favourite is not selectable itself: its click selects that favourite, as on the Mac.
        list.SelectionChanged += (_, _) =>
        {
            if (isUpdating || list.SelectedItem is not Row row) return;
            // The selection stays on a project: the arrows pass over the chats without opening them.
            if (!row.IsChat) store.Select(row.Path);
            if (!row.Selectable) Select();
        };
        list.ItemClick += (_, e) => { if (e.ClickedItem is Row { IsChat: true } row) window.Dialogs.Run(() => store.ShowOpenChat(row.Chat)); };
        Children.Add(list.At(1));
        Children.Add(empty.At(1));
        Children.Add(new OpenChatsPanel(window).At(2));

        store.RowsChanged += Update;
        store.SelectionChanged += () => { Select(); MarkCurrent(); ShowEmpty(rows.Count == 0); };
        window.TabChanged += MarkCurrent;
        Update();
    }

    public void FocusSearch() => search.Focus(FocusState.Keyboard);

    Button ListOptions()
    {
        var button = Ui.IconButton(Icons.Filter, "Opzioni elenco");
        ToolTipService.SetToolTip(button, "Ordina, espandi o comprimi l'elenco");
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            menu.Items.Add(new MenuFlyoutItem { Text = "Ordina per", IsEnabled = false });
            foreach (var (value, name) in new[] { ("recent", "Attività recente"), ("name", "Nome") })
            {
                var item = new RadioMenuFlyoutItem { Text = name, GroupName = "sort", IsChecked = store.Preferences.Sort == value };
                item.Click += (_, _) => window.Dialogs.Run(() => { store.Preferences.Sort = value; return store.Changed(); });
                menu.Items.Add(item);
            }
            if (store.Preferences.Flat) return;
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Ui.Item("Espandi tutto", () => window.Dialogs.Run(() => { store.Preferences.Collapsed.Clear(); return store.Changed(); }), Icons.Down));
            menu.Items.Add(Ui.Item("Comprimi tutto", () => window.Dialogs.Run(store.CollapseAll), Icons.Right));
        };
        button.Flyout = menu;
        return button;
    }

    static string? Location(JsonObject o) => o["location"] is JsonValue v && v.TryGetValue(out string? s) ? s : null;

    static double? Date(JsonObject o) => o["date"] is JsonValue v && v.TryGetValue(out double ms) ? ms : null;

    static Row Read(JsonObject o, bool favorite) => new(o.Text("path"), o.Text("name"), Location(o), (int)o.Number("chats"), (int)o.Number("depth"),
        o["expanded"] == null ? null : o.Flag("expanded"), o.Text("activity"), favorite, o.Flag("selectable"), o.Flag("isContainer"), Date(o),
        Chat: o.Text("chat"), Status: o.Text("status"), IsLast: o.Flag("isLast"));

    static Row Header(string name) => new("", name, null, 0, 0, null, "", false, false, false, null, true);

    void Update()
    {
        var wanted = new List<Row>();
        var favorites = store.Rows.List("favorites").Select(o => Read(o, true)).ToList();
        var projects = store.Rows.List("projects").Select(o => Read(o, false)).ToList();
        if (favorites.Count > 0) { wanted.Add(Header("Preferiti")); wanted.AddRange(favorites); }
        // The Mac always shows this header; here it is left out when empty, so it does not sit under the empty state.
        if (projects.Count > 0) { wanted.Add(Header(favorites.Count > 0 ? "Altri progetti" : "Progetti")); wanted.AddRange(projects); }

        isUpdating = true;
        // Changes only the rows that differ, so the list does not lose its position.
        for (var i = 0; i < wanted.Count; i++)
        {
            if (i >= rows.Count) rows.Add(wanted[i]);
            else if (rows[i] != wanted[i]) rows[i] = wanted[i];
        }
        while (rows.Count > wanted.Count) rows.RemoveAt(rows.Count - 1);
        isUpdating = false;
        Select();
        MarkCurrent();
        ShowEmpty(wanted.Count == 0);
    }

    void Select()
    {
        isUpdating = true;
        list.SelectedItem = rows.FirstOrDefault(r => r.Selectable && Store.Same(r.Path, store.Selected));
        isUpdating = false;
    }

    /// The chat on screen has its own background. Painted on the rows already drawn: replacing them would take the keyboard focus away.
    void MarkCurrent()
    {
        for (var i = 0; i < rows.Count; i++)
            if (rows[i].IsChat && (list.ContainerFromIndex(i) as ListViewItem)?.ContentTemplateRoot is Grid { Tag: Border highlight }) Mark(highlight, rows[i]);
    }

    void Mark(Border highlight, Row row) => highlight.Background = window.ShowsChats && store.VisibleChat?.Id == row.Chat ? Ui.Tint(40) : null;

    void ShowEmpty(bool isEmpty)
    {
        empty.Children.Clear();
        // With no folder chosen, the welcome screen of the main window explains what to do.
        if (!isEmpty || store.IsLoading || store.IsStarting || !store.Roots.Any()) return;
        if (store.Search != "") empty.Children.Add(Ui.Nothing(Ui.Icon(Icons.Search, 32), $"Nessun risultato per “{store.Search}”"));
        else empty.Children.Add(Ui.Nothing(Ui.Icon(Icons.Folder, 32), "Nessun progetto trovato",
            "Un progetto è una cartella con un CLAUDE.md, AGENTS.md o README.md, un repository Git, un manifest come package.json o una chat di Claude."));
        if (store.MissingRoots.Count > 0) empty.Children.Add(Ui.Text("Cartelle non disponibili: " + string.Join(", ", store.MissingRoots), 12, secondary: true, wrap: true));
    }

    /// The second line, as on the Mac: the location in flat lists, then the last activity.
    static string? Caption(Row row)
    {
        // In the tree an unused container is just a level: a caption would only add noise.
        if (row.Location == null && row.IsContainer && row.Chats == 0) return null;
        var activity = row.Date is { } date ? Ui.Relative(date) : "Nessuna chat";
        return string.Join(" · ", new[] { row.Location ?? "", activity }.Where(part => part != ""));
    }

    void Fill(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        cell.Children.Clear();
        cell.ColumnDefinitions.Clear();
        cell.Tag = null;
        e.ItemContainer.ContextFlyout = null;
        if (e.InRecycleQueue || e.Item is not Row row) return;
        e.Handled = true;
        e.ItemContainer.IsHitTestVisible = !row.IsHeader;
        e.ItemContainer.MinHeight = 32;
        e.ItemContainer.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        // The line of a chat takes the whole height, to meet that of the next row.
        e.ItemContainer.VerticalContentAlignment = row.IsChat ? VerticalAlignment.Stretch : VerticalAlignment.Center;
        if (row.IsHeader)
        {
            var title = Ui.Text(row.Name, 12, secondary: true, bold: true);
            title.Margin = new Thickness(0, 8, 0, 0);
            cell.Children.Add(title);
            return;
        }
        var indent = row.Favorite || store.Preferences.Flat ? 0 : row.Depth * 14 + 24;
        if (row.IsChat) { FillChat(cell, e.ItemContainer, row, indent); return; }
        foreach (var width in new[] { new GridLength(indent), Ui.Rest, Ui.Fit }) cell.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        if (row.Expanded is { } isExpanded)
        {
            var arrow = Ui.IconButton(isExpanded ? Icons.Down : Icons.Right, isExpanded ? "Comprimi" : "Espandi",
                () => window.Dialogs.Run(() => store.Toggle(store.Preferences.Collapsed, row.Path)), 10);
            arrow.Padding = new Thickness(4);
            arrow.MinWidth = 24;
            arrow.MinHeight = 24;
            arrow.HorizontalAlignment = HorizontalAlignment.Right;
            cell.Children.Add(arrow);
        }

        // Containers have their own glyph, as on the Mac; the others are filled once they hold chats.
        var icon = Ui.Icon(row.IsContainer ? Icons.Container : row.Chats > 0 ? Icons.FolderFilled : Icons.Folder, 14);
        icon.VerticalAlignment = VerticalAlignment.Center;
        icon.Opacity = row.Selectable ? 1 : 0.65;
        Ui.Themed(icon, "AccentTextFillColorPrimaryBrush", brush => icon.Foreground = brush);
        var names = Ui.Column(0, Ui.Text(row.Name, secondary: !row.Selectable));
        names.VerticalAlignment = VerticalAlignment.Center;
        if (Caption(row) is { } caption) names.Children.Add(Ui.Text(caption, 11, secondary: true));
        var line = Ui.Columns(Ui.Fit, Ui.Rest);
        line.ColumnSpacing = 8;
        line.Margin = new Thickness(0, 5, 0, 5);
        line.Children.Add(icon.At(0, 0));
        line.Children.Add(names.At(0, 1));
        cell.Children.Add(line.At(0, 1));

        var side = Ui.Row(6);
        side.VerticalAlignment = VerticalAlignment.Center;
        if (Ui.Activity(row.Activity, 14) is { } activity) side.Children.Add(activity);
        if (row.Chats > 0) side.Children.Add(Ui.Text(row.Chats.ToString(), 12, secondary: true));
        cell.Children.Add(side.At(0, 2));
        ToolTipService.SetToolTip(cell, row.Path);
        if (row.Selectable) e.ItemContainer.ContextFlyout = ProjectMenu(window, row.Path, row.Chats > 0);
    }

    /// A chat, joined to its folder by a line that starts under the folder's icon. `indent` is where that icon starts.
    void FillChat(Grid cell, SelectorItem container, Row row, double indent)
    {
        const double elbow = 10;
        var center = indent + 7;
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(center + elbow + 2) });
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Rest });

        var line = new Grid();
        line.RowDefinitions.Add(new RowDefinition { Height = Ui.Rest });
        line.RowDefinitions.Add(new RowDefinition { Height = Ui.Rest });
        var down = new Microsoft.UI.Xaml.Shapes.Rectangle { Width = 1, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(center, 0, 0, 0) };
        if (!row.IsLast) SetRowSpan(down, 2);
        var across = new Microsoft.UI.Xaml.Shapes.Rectangle
        {
            Width = elbow, Height = 1, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(center, 0, 0, 0),
        };
        foreach (var part in new[] { down, across })
        {
            Ui.Themed(part, "TextFillColorDisabledBrush", brush => part.Fill = brush);
            line.Children.Add(part);
        }
        cell.Children.Add(line.At(0, 0));

        var title = Ui.Text(OpenChatsPanel.TitleOf(row.Name), 13);
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        title.TextWrapping = TextWrapping.NoWrap;
        title.VerticalAlignment = VerticalAlignment.Center;
        var status = new OpenChatsPanel.RowStatus();
        status.Show(row.Status);
        var content = Ui.Columns(Ui.Fit, Ui.Rest, Ui.Fit);
        content.ColumnSpacing = 6;
        content.Children.Add(OpenChatsPanel.Avatar(row.Chat).At(0, 0));
        content.Children.Add(title.At(0, 1));
        content.Children.Add(status.At(0, 2));
        var highlight = new Border { CornerRadius = new CornerRadius(6), Padding = new Thickness(4, 2, 4, 2), Margin = new Thickness(0, 2, 0, 2), Child = content };
        Mark(highlight, row);
        cell.Tag = highlight;
        cell.Children.Add(highlight.At(0, 1));

        ToolTipService.SetToolTip(cell, $"{OpenChatsPanel.TitleOf(row.Name)}\n{OpenChatsPanel.Words(row.Status)}");
        var menu = new MenuFlyout();
        menu.Items.Add(ChatRename.Item(window, row.Path, row.Chat, () => row.Name));
        menu.Items.Add(Ui.Item("Chiudi chat", () => window.Dialogs.Run(() => OpenChatsPanel.CloseChat(window, row.Chat)), Icons.Close));
        container.ContextFlyout = menu;
    }

    public static MenuFlyout ProjectMenu(MainWindow window, string path, bool hasChats = true)
    {
        var store = window.Store;
        var files = new FileActions(window);
        var menu = new MenuFlyout();
        void Run(Func<Task> work) => window.Dialogs.Run(work);
        // The keys act on the selected project, so they are shown only in its menu.
        MenuFlyoutItem Item(string text, Action click, string? glyph, string action, bool enabled = true)
        {
            var item = Ui.Item(text, click, glyph, enabled);
            if (Store.Same(path, store.Selected)) item.KeyboardAcceleratorTextOverride = store.Keys.Text(action) ?? "";
            return item;
        }
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            menu.Items.Add(Item("Nuova chat", () => window.Dialogs.Run(() => window.Launch(path)), Icons.Chat, Keys.NewChat));
            menu.Items.Add(Item("Continua ultima chat", () => window.Dialogs.Run(() => window.ContinueLast(path)), Icons.Forward, Keys.ContinueLast, hasChats));
            menu.Items.Add(new MenuFlyoutSeparator());
            var isFavorite = store.IsFavorite(path);
            menu.Items.Add(Item(isFavorite ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti",
                () => window.Dialogs.Run(() => store.Toggle(store.Preferences.Favorites, path)), isFavorite ? Icons.StarFilled : Icons.Star, Keys.Favorite));
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Ui.Item("Apri", () => Run(() => { FileActions.Open(path); return Task.CompletedTask; }), Icons.Open));
            menu.Items.Add(Ui.Item("Anteprima", () => Run(() => files.Preview(FileItem.Folder(path))), Icons.Show));
            menu.Items.Add(Ui.Item("Apri nel terminale", () => Run(() => { Terminal.ExternalTerminal.OpenFolder(path); return Task.CompletedTask; }), Icons.Terminal));
            if (Shell.CodeEditor.IsInstalled) menu.Items.Add(Ui.Item("Apri in VS Code", () => Shell.CodeEditor.Open(path), Icons.Code));
            menu.Items.Add(new MenuFlyoutSeparator());
            var isFixed = store.HoldsRoot(path);
            menu.Items.Add(Ui.Item("Rinomina…", () => Run(() => Rename(window, files, path)), Icons.Rename, !isFixed));
            menu.Items.Add(Ui.Item("Duplica", () => Run(async () => { await files.Duplicate([path]); await store.Reload(); }), enabled: !store.Roots.Any(r => Store.Same(r, path))));
            menu.Items.Add(Ui.Item("Copia", () => Run(() => FileActions.Copy([path])), Icons.Copy));
            menu.Items.Add(Ui.Item("Incolla", () => Run(async () => { await files.Paste(path); await store.Reload(); }), Icons.Paste, FileActions.ClipboardHasFiles()));
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Ui.Item("Nuova cartella", () => Run(() => Create(window, files, path, true)), Icons.NewFolder));
            menu.Items.Add(Ui.Item("Nuovo file", () => Run(() => Create(window, files, path, false)), Icons.File));
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Item("Mostra in Esplora file", () => Ui.Reveal(path), Icons.Folder, Keys.Reveal));
            menu.Items.Add(Item("Copia percorso", () => Ui.Copy(path), Icons.Copy, Keys.CopyPath));
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Ui.Item("Sposta nel Cestino", () => Run(() => Trash(window, files, path)), Icons.Delete, !isFixed));
        };
        return menu;
    }

    /// The project shown is reloaded with the list, its files included.
    static async Task Create(MainWindow window, FileActions files, string folder, bool isFolder)
    {
        var path = await files.Create(isFolder, folder);
        try { await files.Rename(new FileItem(path, Path.GetFileName(path), isFolder, null, null)); }
        finally { await window.Store.Reload(); }
    }

    static async Task Rename(MainWindow window, FileActions files, string path)
    {
        if (!await HasNoOpenChats(window, path)) return;
        var renamed = await files.Rename(FileItem.Folder(path),
            "Claude Code collega le chat al percorso della cartella: quelle già salvate non compariranno più nell'elenco, finché la cartella non riprende il nome di prima.");
        if (renamed != null) await window.Store.Renamed(path, renamed);
    }

    static async Task Trash(MainWindow window, FileActions files, string path)
    {
        if (!await HasNoOpenChats(window, path)) return;
        if (!await window.Dialogs.Confirm($"Spostare “{Path.GetFileName(path)}” nel Cestino?", $"{path}\n\nLa cartella verrà spostata con tutto quello che contiene.", "Sposta nel Cestino")) return;
        await window.Releasing(path, () => Task.FromResult(files.Trash([path])));
        await window.Store.Reload();
    }

    /// Claude is working in that folder: without it, its chats would break.
    static async Task<bool> HasNoOpenChats(MainWindow window, string path)
    {
        if (!window.Store.HasOpenChats(path)) return true;
        await window.Dialogs.Tell("Ci sono chat aperte in questa cartella", "Chiudile dalla barra laterale, poi riprova.");
        return false;
    }
}
