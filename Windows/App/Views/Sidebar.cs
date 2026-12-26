using System.Collections.ObjectModel;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;

namespace ClaudeCollection.Views;

/// The folders, already in order: the engine decides levels, order and what a search finds.
sealed partial class Sidebar : Grid
{
    sealed record Row(string Path, string Name, string Location, int Chats, int Depth, bool? Expanded, string Activity, bool Favorite, bool Selectable, bool IsHeader = false)
    {
        /// What Windows reads aloud.
        public override string ToString() => Name;
    }

    readonly MainWindow window;
    readonly Store store;
    readonly ObservableCollection<Row> rows = [];
    readonly ListView list;
    readonly StackPanel empty = new() { Spacing = 12, Margin = new Thickness(20), VerticalAlignment = VerticalAlignment.Center };
    readonly StackPanel limits = new() { Spacing = 4, Margin = new Thickness(16, 8, 16, 12) };
    bool isUpdating;

    public Sidebar(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        foreach (var height in new[] { Ui.Fit, Ui.Rest, Ui.Fit }) RowDefinitions.Add(new RowDefinition { Height = height });

        var search = new AutoSuggestBox { PlaceholderText = "Cerca progetti", QueryIcon = new SymbolIcon(Symbol.Find) };
        search.TextChanged += (_, _) => window.Dialogs.Run(() => store.SetSearch(search.Text));
        var tools = Ui.Row(2,
            Ui.IconButton(Icons.NewFolder, "Nuovo progetto (Ctrl+Maiusc+N)", () => window.Dialogs.Run(window.NewProject)),
            ListOptions(),
            Ui.IconButton(Icons.Refresh, "Aggiorna (F5)", () => window.Dialogs.Run(store.Reload)),
            Ui.IconButton(Icons.Settings, "Impostazioni", () => window.Dialogs.Run(window.ShowSettings)));
        var top = Ui.Column(6, search, tools);
        top.Margin = new Thickness(12, 4, 12, 4);
        Children.Add(top);

        list = new ListView
        {
            ItemsSource = rows, SelectionMode = ListViewSelectionMode.Single,
            // Only the visible rows are built: there can be thousands.
            ItemTemplate = (DataTemplate)XamlReader.Load("<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid/></DataTemplate>"),
        };
        list.ContainerContentChanging += Fill;
        list.SelectionChanged += (_, _) => { if (!isUpdating && list.SelectedItem is Row { Selectable: true } row) store.Select(row.Path); };
        Children.Add(list.At(1));
        Children.Add(empty.At(1));
        Children.Add(limits.At(2));

        store.RowsChanged += Update;
        store.SelectionChanged += Select;
        store.LimitsChanged += ShowLimits;
        Update();
    }

    Button ListOptions()
    {
        var button = Ui.IconButton(Icons.Filter, "Opzioni elenco");
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            foreach (var (value, name) in new[] { ("recent", "Ordina per attività recente"), ("name", "Ordina per nome") })
            {
                var item = new RadioMenuFlyoutItem { Text = name, GroupName = "sort", IsChecked = store.Preferences.Sort == value };
                item.Click += (_, _) => window.Dialogs.Run(() => { store.Preferences.Sort = value; return store.Changed(); });
                menu.Items.Add(item);
            }
            if (store.Preferences.Flat) return;
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Ui.Item("Espandi tutto", () => window.Dialogs.Run(() => { store.Preferences.Collapsed.Clear(); return store.Changed(); })));
            menu.Items.Add(Ui.Item("Comprimi tutto", () => window.Dialogs.Run(store.CollapseAll)));
        };
        button.Flyout = menu;
        return button;
    }

    static Row Read(JsonObject o, bool favorite) => new(o.Text("path"), o.Text("name"), o.Text("location"), (int)o.Number("chats"), (int)o.Number("depth"),
        o["expanded"] == null ? null : o.Flag("expanded"), o.Text("activity"), favorite, o.Flag("selectable"));

    static Row Header(string name) => new("", name, "", 0, 0, null, "", false, false, true);

    void Update()
    {
        var wanted = new List<Row>();
        var favorites = store.Rows.List("favorites").Select(o => Read(o, true)).ToList();
        var projects = store.Rows.List("projects").Select(o => Read(o, false)).ToList();
        if (favorites.Count > 0) { wanted.Add(Header("Preferiti")); wanted.AddRange(favorites); }
        if (projects.Count > 0) { wanted.Add(Header("Progetti")); wanted.AddRange(projects); }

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
        ShowEmpty(wanted.Count == 0);
    }

    void Select()
    {
        isUpdating = true;
        list.SelectedItem = rows.FirstOrDefault(r => r.Selectable && Store.Same(r.Path, store.Selected));
        isUpdating = false;
    }

    void ShowEmpty(bool isEmpty)
    {
        empty.Children.Clear();
        if (!isEmpty || store.IsLoading) return;
        if (!store.Roots.Any())
        {
            empty.Children.Add(Ui.Text("Benvenuto in ClaudeCollection", 16, bold: true, wrap: true));
            empty.Children.Add(Ui.Text("Scegli una o più cartelle che contengono i tuoi progetti. Verranno cercati anche nelle sottocartelle.", secondary: true, wrap: true));
            empty.Children.Add(Ui.Button("Scegli cartella…", () => window.Dialogs.Run(window.AddRoot), accent: true));
        }
        else if (store.Search != "") empty.Children.Add(Ui.Text($"Nessun risultato per “{store.Search}”", secondary: true, wrap: true));
        else
        {
            empty.Children.Add(Ui.Text("Nessun progetto trovato", 16, bold: true, wrap: true));
            empty.Children.Add(Ui.Text("Un progetto è una cartella con un CLAUDE.md, AGENTS.md o README.md, un repository Git, un manifest come package.json o una chat di Claude.", secondary: true, wrap: true));
        }
        if (store.MissingRoots.Count > 0) empty.Children.Add(Ui.Text("Cartelle non disponibili: " + string.Join(", ", store.MissingRoots), 12, secondary: true, wrap: true));
    }

    void Fill(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        cell.Children.Clear();
        cell.ColumnDefinitions.Clear();
        e.ItemContainer.ContextFlyout = null;
        if (e.InRecycleQueue || e.Item is not Row row) return;
        e.Handled = true;
        e.ItemContainer.IsHitTestVisible = !row.IsHeader;
        e.ItemContainer.MinHeight = 32;
        e.ItemContainer.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        if (row.IsHeader)
        {
            var title = Ui.Text(row.Name, 12, secondary: true, bold: true);
            title.Margin = new Thickness(0, 8, 0, 0);
            cell.Children.Add(title);
            return;
        }
        foreach (var width in new[] { new GridLength(row.Favorite || store.Preferences.Flat ? 0 : row.Depth * 14 + 24), Ui.Rest, Ui.Fit }) cell.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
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
        var names = Ui.Column(0, Ui.Text(row.Name, secondary: !row.Selectable, bold: row.IsHeader));
        names.VerticalAlignment = VerticalAlignment.Center;
        if (row.Location != "") names.Children.Add(Ui.Text(row.Location, 11, secondary: true));
        cell.Children.Add(names.At(0, 1));
        var side = Ui.Row(6);
        if (row.Activity != "")
        {
            var isWaiting = row.Activity == "waiting";
            side.Children.Add(isWaiting ? new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 8, Height = 8, Fill = Ui.Orange(), VerticalAlignment = VerticalAlignment.Center }
                : new ProgressRing { Width = 14, Height = 14, MinWidth = 14, MinHeight = 14 });
            ToolTipService.SetToolTip(side, isWaiting ? "Claude aspetta una tua risposta" : "Claude sta lavorando");
        }
        if (row.Chats > 0) side.Children.Add(Ui.Text(row.Chats.ToString(), 12, secondary: true));
        cell.Children.Add(side.At(0, 2));
        ToolTipService.SetToolTip(cell, row.Path);
        if (row.Selectable) e.ItemContainer.ContextFlyout = ProjectMenu(window, row.Path);
    }

    public static MenuFlyout ProjectMenu(MainWindow window, string path)
    {
        var store = window.Store;
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            menu.Items.Add(Ui.Item("Nuova chat", () => window.Dialogs.Run(() => window.Launch(path)), Icons.Add));
            menu.Items.Add(Ui.Item("Continua ultima chat", () => window.Dialogs.Run(() => window.ContinueLast(path))));
            menu.Items.Add(new MenuFlyoutSeparator());
            var isFavorite = store.IsFavorite(path);
            menu.Items.Add(Ui.Item(isFavorite ? "Togli dai preferiti" : "Aggiungi ai preferiti",
                () => window.Dialogs.Run(() => store.Toggle(store.Preferences.Favorites, path)), isFavorite ? Icons.StarFilled : Icons.Star));
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Ui.Item("Mostra in Esplora file", () => Ui.Reveal(path), Icons.Folder));
            menu.Items.Add(Ui.Item("Copia percorso", () => Ui.Copy(path), Icons.Copy));
        };
        return menu;
    }

    void ShowLimits()
    {
        limits.Children.Clear();
        foreach (var limit in store.Limits.List("windows"))
        {
            if (limit["used"] == null) continue;
            var line = Ui.Columns(Ui.Rest, Ui.Fit);
            line.Children.Add(Ui.Text(limit.Text("name"), 12, secondary: true));
            line.Children.Add(Ui.Text(limit.Text("short"), 12).At(0, 1));
            var used = new ProgressBar { Minimum = 0, Maximum = 100, Value = limit.Number("used") };
            if (limit.Text("risk") == "over") used.Foreground = Ui.Red();
            else if (limit.Text("risk") == "tight") used.Foreground = Ui.Orange();
            var item = Ui.Column(3, line, used);
            ToolTipService.SetToolTip(item, $"{limit.Text("verdict")}\n{limit.Text("age")}".Trim());
            limits.Children.Add(item);
        }
    }
}
