using System.Collections.ObjectModel;
using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using ClaudeCollection.Terminal;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;
using Windows.UI.Core;

namespace ClaudeCollection.Views;

/// The files of the selected project: a tree, a search and what Explorer does with files.
sealed partial class FilesPage : Grid
{
    enum SortKey { Name, Date, Size }

    /// A file or folder of the project, as the engine lists it.
    sealed record FileItem(string Path, string Name, bool IsDirectory, double? Size, double? Date)
    {
        public static FileItem From(JsonObject o) =>
            new(o.Text("path"), o.Text("name"), o.Flag("isDirectory"), Optional(o, "size"), Optional(o, "date"));
    }

    /// One line of the list. Folder is the place of a search result, empty in the tree.
    sealed record Row(FileItem Item, int Depth, bool? Expanded, string Folder)
    {
        /// What Windows reads aloud.
        public override string ToString() => Item.IsDirectory ? $"{Item.Name}, cartella" : Item.Name;
    }

    static readonly GridLength[] Widths = [Ui.Rest, new GridLength(160), new GridLength(100)];
    static readonly HashSet<string> ImageTypes = new(StringComparer.OrdinalIgnoreCase) { ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp" };

    readonly MainWindow window;
    readonly Store store;
    readonly AutoSuggestBox searchBox = new() { PlaceholderText = "Cerca file nel progetto", QueryIcon = new SymbolIcon(Symbol.Find) };
    readonly Button hidden;
    readonly Grid header = Ui.Columns(Ui.Rest, new GridLength(160), new GridLength(100));
    readonly ListView list;
    readonly StackPanel empty = new() { Spacing = 12, Margin = new Thickness(20), VerticalAlignment = VerticalAlignment.Center };
    readonly ProgressRing ring = new() { Width = 28, Height = 28 };
    readonly ObservableCollection<Row> rows = [];
    readonly HashSet<string> expanded = new(StringComparer.OrdinalIgnoreCase);
    Dictionary<string, List<FileItem>> children = new(StringComparer.OrdinalIgnoreCase);
    List<FileItem> hits = [];
    string? root;
    string query = "";
    /// Why the project cannot be listed, if it cannot.
    string problem = "";
    SortKey sort = SortKey.Name;
    bool descending, loading, searching, isDraggingOwn;
    /// Changes with the project: answers to an older project are then ignored.
    int generation;
    /// Changes with every search: only the last one is shown.
    int searchVersion;

    public FilesPage(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        foreach (var height in new[] { Ui.Fit, Ui.Fit, Ui.Rest }) RowDefinitions.Add(new RowDefinition { Height = height });

        // Dropped files go to the folder under the pointer, or to the project folder.
        AllowDrop = true;
        Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent); // without one, the empty space would not receive them
        DragOver += (_, e) =>
        {
            // Never "move" for what comes from elsewhere: Explorer would then delete the originals.
            if (root != null && e.DataView.Contains(StandardDataFormats.StorageItems)) e.AcceptedOperation = isDraggingOwn ? DataPackageOperation.Move : DataPackageOperation.Copy;
        };
        Drop += (_, e) =>
        {
            if (root is not { } project || !e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            var deferral = e.GetDeferral();
            var target = RowUnder(e)?.Item is { IsDirectory: true } folder ? folder.Path : project;
            Run(async () =>
            {
                try { await Receive((await e.DataView.GetStorageItemsAsync()).Select(i => i.Path), project, target); }
                finally { deferral.Complete(); }
            });
        };

        searchBox.TextChanged += (_, _) => Searched(searchBox.Text);
        hidden = Ui.IconButton(Icons.Show, "Mostra file nascosti", () => Run(ToggleHidden));
        SetHiddenLabel();
        var tools = Ui.Row(2,
            hidden,
            Tool(Icons.Folder, "Apri in Esplora file", "Apri la cartella in Esplora file", () => Ui.Reveal(root ?? "")),
            Tool(Icons.Terminal, "Apri nel terminale", "Apri la cartella nel terminale", () => { if (root is { } path) ExternalTerminal.OpenFolder(path); }));
        var bar = Ui.Columns(Ui.Rest, Ui.Fit);
        bar.ColumnSpacing = 8;
        bar.Margin = new Thickness(12, 4, 12, 4);
        searchBox.MaxWidth = 300;
        searchBox.HorizontalAlignment = HorizontalAlignment.Left;
        bar.Children.Add(searchBox.At(0, 0));
        bar.Children.Add(tools.At(0, 1));
        Children.Add(bar.At(0));

        header.Margin = new Thickness(12, 0, 12, 0);
        BuildHeader();
        Children.Add(header.At(1));

        list = new ListView
        {
            ItemsSource = rows, SelectionMode = ListViewSelectionMode.Extended, IsItemClickEnabled = false,
            CanDragItems = true, CanReorderItems = false, ContextFlyout = EmptyMenu(),
            // Only the visible rows are built: a folder can hold thousands of files.
            ItemTemplate = (DataTemplate)XamlReader.Load("<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid/></DataTemplate>"),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(list, "Elenco dei file");
        list.ContainerContentChanging += Fill;
        list.DoubleTapped += (_, e) => { if (RowAt(e.OriginalSource) is { } row) Run(() => OpenAll(new[] { row.Item })); };
        // Before the list, which would take Enter and Space for itself.
        list.PreviewKeyDown += Typed;
        list.DragItemsStarting += StartDrag;
        list.DragItemsCompleted += (_, _) => isDraggingOwn = false;
        Children.Add(list.At(2));

        empty.ContextFlyout = EmptyMenu();
        empty.PreviewKeyDown += Typed;
        // A click in an empty folder gives the focus, as one on a row does.
        TappedEventHandler focus = (_, _) => { if (rows.Count == 0) list.Focus(FocusState.Pointer); };
        list.Tapped += focus;
        empty.Tapped += focus;
        Children.Add(empty.At(2));

        Redraw();
    }

    /// Called when the page is shown, when the project changes and when the app comes back. Same project: reloads and keeps what was open.
    public void Show(string? project)
    {
        if (!Store.Same(project, root))
        {
            root = project;
            generation++;
            expanded.Clear();
            children.Clear();
            hits = [];
            query = "";
            searchVersion++;
            problem = "";
            searchBox.Text = "";
            list.SelectedItems.Clear();
            // Setting the source again puts the list back at the top.
            list.ItemsSource = null;
            rows.Clear();
            list.ItemsSource = rows;
        }
        header.Visibility = root == null ? Visibility.Collapsed : Visibility.Visible;
        Run(Reload);
        Redraw();
    }

    void Run(Func<Task> work) => window.Dialogs.Run(work);

    /// A toolbar button: the name is the label of the Mac, the tip its longer help.
    static Button Tool(string glyph, string name, string tip, Action click)
    {
        var button = Ui.IconButton(glyph, name, click);
        ToolTipService.SetToolTip(button, tip);
        return button;
    }

    // Tree and search

    async Task Reload()
    {
        if (root is not { } project) return;
        var mine = generation;
        loading = true;
        try
        {
            List<FileItem> top;
            try { top = await ListFolder(project); }
            catch (EngineException e)
            {
                if (mine == generation) { problem = e.Message; children.Clear(); }
                return;
            }
            if (mine != generation) return;
            problem = "";
            var fresh = new Dictionary<string, List<FileItem>>(StringComparer.OrdinalIgnoreCase) { [project] = top };
            // Folders that are open are listed again, so the tree shows what is new; the closed ones are read when opened.
            foreach (var folder in expanded.ToList())
            {
                if (Store.Same(folder, project)) continue;
                try { fresh[folder] = await ListFolder(folder); }
                catch (EngineException) { expanded.Remove(folder); } // it is gone
                if (mine != generation) return;
            }
            // A folder opened in the meantime was read by who opened it.
            foreach (var folder in expanded) if (!fresh.ContainsKey(folder) && children.TryGetValue(folder, out var entries)) fresh[folder] = entries;
            children = fresh;
            if (query != "") await FetchHits(searchVersion);
        }
        finally
        {
            loading = false;
            Redraw();
        }
    }

    async Task<List<FileItem>> ListFolder(string folder)
    {
        var found = await store.Engine.Ask("files.list", new JsonObject { ["path"] = folder, ["showHidden"] = store.Preferences.ShowHiddenFiles });
        return found.List("files").Select(FileItem.From).ToList();
    }

    /// Waits for the last key: a search per letter would be slow and the answers could come out of order.
    void Searched(string text)
    {
        var mine = ++searchVersion;
        query = text.Trim();
        hits = [];
        if (query == "" || root == null)
        {
            searching = false;
            Redraw();
            return;
        }
        searching = true;
        Redraw();
        Run(async () =>
        {
            await Task.Delay(250);
            if (mine == searchVersion) await FetchHits(mine);
        });
    }

    async Task FetchHits(int version)
    {
        if (root is not { } project) return;
        searching = true;
        Redraw();
        try
        {
            var found = await store.Engine.Ask("files.search", new JsonObject
            {
                ["path"] = project, ["text"] = query, ["showHidden"] = store.Preferences.ShowHiddenFiles,
            });
            if (version == searchVersion) hits = found.List("files").Select(FileItem.From).ToList();
        }
        finally
        {
            if (version == searchVersion)
            {
                searching = false;
                Redraw();
            }
        }
    }

    async Task ToggleFolder(FileItem folder)
    {
        if (expanded.Remove(folder.Path)) { Redraw(); return; }
        var mine = generation;
        // Read the first time it is opened; after that the reloads keep it up to date.
        if (!children.ContainsKey(folder.Path))
        {
            var entries = await ListFolder(folder.Path);
            if (mine != generation) return;
            children[folder.Path] = entries;
        }
        expanded.Add(folder.Path);
        Redraw();
    }

    async Task ToggleHidden()
    {
        var preferences = store.Preferences;
        preferences.ShowHiddenFiles = !preferences.ShowHiddenFiles;
        preferences.Save();
        SetHiddenLabel();
        await Reload();
    }

    void SetHiddenLabel()
    {
        var shown = store.Preferences.ShowHiddenFiles;
        var name = shown ? "Nascondi file nascosti" : "Mostra file nascosti";
        ((FontIcon)hidden.Content).Glyph = shown ? Icons.Hide : Icons.Show;
        ToolTipService.SetToolTip(hidden, name);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(hidden, name);
    }

    void SortBy(SortKey key)
    {
        if (sort == key) descending = !descending;
        else { sort = key; descending = false; }
        BuildHeader();
        Redraw();
    }

    /// Folders first when sorting by name; the other keys order the siblings among themselves.
    IEnumerable<FileItem> Sorted(IEnumerable<FileItem> items)
    {
        var byName = StringComparer.Create(CultureInfo.CurrentCulture, ignoreCase: true);
        var ordered = sort switch
        {
            SortKey.Date => descending ? items.OrderByDescending(i => i.Date ?? 0) : items.OrderBy(i => i.Date ?? 0),
            SortKey.Size => descending ? items.OrderByDescending(i => i.Size ?? -1) : items.OrderBy(i => i.Size ?? -1),
            _ => items.OrderBy(i => i.IsDirectory ? 0 : 1),
        };
        return sort == SortKey.Name && descending ? ordered.ThenByDescending(i => i.Name, byName) : ordered.ThenBy(i => i.Name, byName);
    }

    void Flatten(string folder, int depth, List<Row> into)
    {
        if (!children.TryGetValue(folder, out var entries)) return;
        foreach (var item in Sorted(entries))
        {
            var open = item.IsDirectory ? expanded.Contains(item.Path) : (bool?)null;
            into.Add(new Row(item, depth, open, ""));
            if (open == true) Flatten(item.Path, depth + 1, into);
        }
    }

    /// Rebuilds the rows from the state. Changes only the rows that differ, so the list keeps its place.
    void Redraw()
    {
        var keep = Selected().Select(i => i.Path).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var wanted = new List<Row>();
        if (query != "") wanted.AddRange(Sorted(hits).Select(i => new Row(i, 0, null, RelativeFolder(i.Path))));
        else if (root != null) Flatten(root, 0, wanted);

        for (var i = 0; i < wanted.Count; i++)
        {
            if (i >= rows.Count) rows.Add(wanted[i]);
            else if (rows[i] != wanted[i]) rows[i] = wanted[i];
        }
        while (rows.Count > wanted.Count) rows.RemoveAt(rows.Count - 1);

        // Replaced rows lose their selection: it is given back to the same files.
        list.SelectedItems.Clear();
        foreach (var row in rows) if (keep.Contains(row.Item.Path)) list.SelectedItems.Add(row);
        ShowState();
    }

    string RelativeFolder(string path)
    {
        var relative = Path.GetRelativePath(root ?? "", Path.GetDirectoryName(path) ?? "");
        return relative == "." ? "\\" : relative;
    }

    void ShowState()
    {
        empty.Children.Clear();
        var waiting = (loading || searching) && rows.Count == 0;
        ring.IsActive = waiting;
        if (waiting) empty.Children.Add(ring);
        else if (rows.Count == 0)
        {
            if (root == null) empty.Children.Add(Ui.Text("Scegli un progetto dalla barra laterale per vedere i suoi file.", secondary: true, wrap: true));
            else if (problem != "") empty.Children.Add(Ui.Text(problem, secondary: true, wrap: true));
            else if (query != "") empty.Children.Add(Ui.Nothing(Ui.Icon(Icons.Search, 48), $"Nessun risultato per “{query}”"));
            else empty.Children.Add(Ui.Nothing(Ui.Icon(Icons.Folder, 48), "Cartella vuota", "Trascina o incolla qui dei file, oppure creane di nuovi con il tasto destro.",
                Ui.Button("Nuova cartella", () => Run(() => NewItem(true, Target())))));
        }
        list.IsTabStop = rows.Count == 0; // without rows only the list itself can have the focus that Ctrl+V needs
        empty.Visibility = waiting || rows.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    // Header

    void BuildHeader()
    {
        header.Children.Clear();
        header.Children.Add(HeaderButton("Nome", SortKey.Name).At(0, 0));
        header.Children.Add(HeaderButton("Modificato", SortKey.Date).At(0, 1));
        header.Children.Add(HeaderButton("Dimensione", SortKey.Size).At(0, 2));
    }

    Button HeaderButton(string label, SortKey key)
    {
        var content = Ui.Row(4, Ui.Text(label, 12, secondary: true, bold: true));
        if (sort == key)
        {
            // The arrow points up when the order is ascending.
            var arrow = Ui.Icon(Icons.Down, 10);
            arrow.RenderTransformOrigin = new(0.5, 0.5);
            if (!descending) arrow.RenderTransform = new RotateTransform { Angle = 180 };
            content.Children.Add(arrow);
        }
        var button = new Button
        {
            Content = content, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
            Padding = new Thickness(6, 4, 6, 4), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
        };
        var name = $"Ordina per {label.ToLowerInvariant()}";
        ToolTipService.SetToolTip(button, name);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, name);
        button.Click += (_, _) => SortBy(key);
        return button;
    }

    // List rows

    void Fill(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        cell.Children.Clear();
        cell.ColumnDefinitions.Clear();
        e.ItemContainer.ContextFlyout = null;
        if (e.InRecycleQueue || e.Item is not Row row) return;
        e.Handled = true;
        e.ItemContainer.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        e.ItemContainer.MinHeight = 30;
        // By position, so that a reused row gets the right stripe.
        Stripe(e.ItemContainer, e.ItemIndex);
        foreach (var width in Widths) cell.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        var size = row.Item.Size is { } bytes && !row.Item.IsDirectory ? FormatSize(bytes) : "—";
        cell.Children.Add(NameCell(row).At(0, 0));
        cell.Children.Add(Ui.Text(row.Item.Date is { } ms ? FormatDate(ms) : "—", 12, secondary: true).At(0, 1));
        cell.Children.Add(Ui.Text(size, 12, secondary: true).At(0, 2));
        e.ItemContainer.ContextFlyout = RowMenu(row);
    }

    /// Every other row has a background, as the Mac's alternating rows.
    static void Stripe(Control container, int index) =>
        container.Background = index % 2 == 1 ? Ui.Tint(12) : new SolidColorBrush(Microsoft.UI.Colors.Transparent);

    Grid NameCell(Row row)
    {
        var name = Ui.Columns(Ui.Fit, Ui.Fit, Ui.Rest, Ui.Fit);
        name.ColumnSpacing = 6;
        // Indentation, then the arrow of a folder; a file only keeps the space.
        UIElement arrow = new Border { Width = 24 };
        if (row.Expanded is { } open)
        {
            var label = open ? "Comprimi" : "Espandi";
            var button = Ui.IconButton(open ? Icons.Down : Icons.Right, $"{label} {row.Item.Name}", () => Run(() => ToggleFolder(row.Item)), 10);
            button.Padding = new Thickness(4);
            button.MinWidth = 24;
            button.MinHeight = 24;
            arrow = button;
        }
        name.Children.Add(Ui.Row(0, new Border { Width = row.Depth * 20 }, arrow).At(0, 0));
        name.Children.Add(FileIcons.Element(row.Item.Path, row.Item.IsDirectory).At(0, 1));
        name.Children.Add(Ui.Text(row.Item.Name).At(0, 2));
        if (row.Folder != "")
        {
            var folder = Ui.Text(row.Folder, 12, secondary: true);
            folder.MaxWidth = 260;
            name.Children.Add(folder.At(0, 3));
        }
        return name;
    }

    MenuFlyout RowMenu(Row row)
    {
        var menu = new MenuFlyout { Items = { new MenuFlyoutSeparator() } }; // an empty one might not open; its items depend on the moment
        menu.Opening += (_, _) =>
        {
            // Right-clicking a row that is not selected acts on that row alone.
            if (!list.SelectedItems.Contains(row))
            {
                list.SelectedItems.Clear();
                list.SelectedItems.Add(row);
            }
            var items = Selected();
            var single = items.Count == 1 ? items[0] : null;
            menu.Items.Clear();
            menu.Items.Add(Ui.Item("Apri", () => Run(() => OpenAll(items)), Icons.Open));
            if (single is { IsDirectory: false }) menu.Items.Add(Ui.Item("Apri con…", () => Run(() => OpenWith(single!))));
            menu.Items.Add(Ui.Item("Anteprima", () => Run(() => Preview(items[0])), Icons.Show));
            menu.Items.Add(new MenuFlyoutSeparator());
            if (single is { } only) menu.Items.Add(Ui.Item("Rinomina…", () => Run(() => Rename(only)), Icons.Rename));
            menu.Items.Add(Ui.Item("Duplica", () => Run(() => Duplicate(items))));
            menu.Items.Add(Ui.Item("Copia", () => Run(() => CopyFiles(items)), Icons.Copy));
            menu.Items.Add(Ui.Item("Incolla", () => Run(() => Paste(Target())), Icons.Paste, ClipboardHasFiles()));
            menu.Items.Add(new MenuFlyoutSeparator());
            if (single != null)
            {
                menu.Items.Add(Ui.Item("Nuova cartella", () => Run(() => NewItem(true, Target())), Icons.NewFolder));
                menu.Items.Add(Ui.Item("Nuovo file", () => Run(() => NewItem(false, Target())), Icons.File));
                menu.Items.Add(new MenuFlyoutSeparator());
            }
            // One window per item, as the Mac reveals them all; not more than ten at once.
            menu.Items.Add(Ui.Item("Mostra in Esplora file", () => { foreach (var item in items.Take(10)) Ui.Reveal(item.Path); }, Icons.Folder));
            menu.Items.Add(Ui.Item("Copia percorso", () => Ui.Copy(string.Join(Environment.NewLine, items.Select(i => i.Path))), Icons.Copy));
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Ui.Item("Sposta nel Cestino", () => Run(() => Trash(items)), Icons.Delete));
        };
        return menu;
    }

    /// For the empty space: the new items and the paste go to the project folder.
    MenuFlyout EmptyMenu()
    {
        var menu = new MenuFlyout { Items = { new MenuFlyoutSeparator() } }; // an empty one might not open; its items depend on the moment
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            if (root is not { } project) return;
            menu.Items.Add(Ui.Item("Nuova cartella", () => Run(() => NewItem(true, project)), Icons.NewFolder));
            menu.Items.Add(Ui.Item("Nuovo file", () => Run(() => NewItem(false, project)), Icons.File));
            menu.Items.Add(Ui.Item("Incolla", () => Run(() => Paste(project)), Icons.Paste, ClipboardHasFiles()));
        };
        return menu;
    }

    // Selection and targets

    List<FileItem> Selected() => list.SelectedItems.OfType<Row>().Select(r => r.Item).ToList();

    /// Where new and pasted items go: the selected folder, the folder of the selected file, or the project.
    string Target()
    {
        var selected = Selected();
        if (selected.Count != 1) return root!;
        var only = selected[0];
        return only.IsDirectory ? only.Path : Path.GetDirectoryName(only.Path) ?? root!;
    }

    void Highlight(string path)
    {
        list.SelectedItems.Clear();
        var row = rows.FirstOrDefault(r => Store.Same(r.Item.Path, path));
        if (row == null) return;
        list.SelectedItems.Add(row);
        list.ScrollIntoView(row);
    }

    Row? RowUnder(DragEventArgs e) =>
        VisualTreeHelper.FindElementsInHostCoordinates(e.GetPosition(null), list).OfType<ListViewItem>().FirstOrDefault()?.Content as Row;

    /// The row of a click; none for its arrow, which already does something.
    static Row? RowAt(object? source)
    {
        for (var node = source as DependencyObject; node != null; node = VisualTreeHelper.GetParent(node))
        {
            if (node is Button) return null;
            if (node is ListViewItem item) return item.Content as Row;
        }
        return null;
    }

    void Typed(object sender, KeyRoutedEventArgs e)
    {
        if (root == null) return;
        var control = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down);
        if (rows.Count == 0 && query == "" && control && e.Key == VirtualKey.V)
        {
            e.Handled = true;
            Run(() => Paste(Target()));
            return;
        }
        // Not while the arrow of a folder has the focus.
        if (e.OriginalSource is not ListViewItem) return;
        var selected = Selected();
        switch (e.Key)
        {
            case VirtualKey.F2 when selected.Count == 1:
                e.Handled = true;
                Run(() => Rename(selected[0]));
                break;
            case VirtualKey.Delete when selected.Count > 0:
                e.Handled = true;
                Run(() => Trash(selected));
                break;
            // With Shift it copies the path, as in the rest of the window.
            case VirtualKey.C when control && !InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down) && selected.Count > 0:
                e.Handled = true;
                Run(() => CopyFiles(selected));
                break;
            case VirtualKey.V when control:
                e.Handled = true;
                Run(() => Paste(Target()));
                break;
            case VirtualKey.Enter when selected.Count > 0:
                e.Handled = true;
                Run(() => OpenAll(selected));
                break;
            case VirtualKey.Right or VirtualKey.Left when selected.Count == 1 && selected[0].IsDirectory && query == "" && expanded.Contains(selected[0].Path) == (e.Key == VirtualKey.Left):
                e.Handled = true;
                Run(async () =>
                {
                    await ToggleFolder(selected[0]);
                    // Its row is a new one: without the focus the next key would do nothing.
                    list.UpdateLayout();
                    if (list.SelectedItem is { } row) (list.ContainerFromItem(row) as ListViewItem)?.Focus(FocusState.Keyboard);
                });
                break;
            case VirtualKey.Space when selected.Count > 0:
                e.Handled = true;
                Run(() => Preview(selected[0]));
                break;
        }
    }

    // Actions

    /// Checks that the item is still there; if not, says so and reloads the list.
    async Task<bool> Present(string path)
    {
        if (File.Exists(path) || Directory.Exists(path)) return true;
        // As the Mac: no message, the list is simply brought up to date.
        await Reload();
        return false;
    }

    /// Opens each item as the Mac does: a file in its app, a folder in a window of its own.
    async Task OpenAll(IReadOnlyList<FileItem> items)
    {
        foreach (var item in items)
        {
            if (!await Present(item.Path)) return;
            Process.Start(new ProcessStartInfo(item.Path) { UseShellExecute = true });
        }
    }

    async Task OpenWith(FileItem item)
    {
        if (!await Present(item.Path)) return;
        Process.Start(new ProcessStartInfo("rundll32.exe", "shell32.dll,OpenAs_RunDLL " + item.Path));
    }

    async Task Preview(FileItem item)
    {
        if (!await Present(item.Path)) return;
        var dialog = new ContentDialog
        {
            Title = item.Name, CloseButtonText = "Chiudi", DefaultButton = ContentDialogButton.Close,
            Content = new ProgressRing { IsActive = true, Width = 32, Height = 32 },
        };
        var shown = window.Dialogs.Show(dialog);
        dialog.Content = await PreviewContent(item);
        await shown;
    }

    /// Images are shown; text is read from its first 200 KB; anything else, or a file with a zero byte near its start, gets only its details.
    async Task<UIElement> PreviewContent(FileItem item)
    {
        if (item.IsDirectory) return Details(item);
        try
        {
            if (ImageTypes.Contains(Path.GetExtension(item.Path)))
                return new Image { Source = new BitmapImage(new Uri(item.Path)), MaxWidth = 720, MaxHeight = 480, Stretch = Stretch.Uniform };
            var (head, truncated) = await Task.Run(() => ReadHead(item.Path));
            if (Array.IndexOf(head, (byte)0, 0, Math.Min(head.Length, 8000)) >= 0) return Details(item);
            var text = Encoding.UTF8.GetString(head);
            if (truncated) text += "\n\n… (mostrati i primi 200 KB)";
            return new ScrollViewer
            {
                MaxHeight = 480,
                Content = new TextBlock { Text = text, FontFamily = new FontFamily("Consolas"), IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap },
            };
        }
        catch (Exception e)
        {
            // The dialog must still close, or no other dialog can open.
            Log.Write(e);
            return Ui.Text($"Impossibile leggere il file: {e.Message}", secondary: true, wrap: true);
        }
    }

    static (byte[] Head, bool Truncated) ReadHead(string path)
    {
        using var stream = File.OpenRead(path);
        var buffer = new byte[200 * 1024];
        var read = stream.ReadAtLeast(buffer, buffer.Length, throwOnEndOfStream: false);
        return (buffer[..read], stream.Length > read);
    }

    static UIElement Details(FileItem item) => Ui.Column(6,
        Ui.Text(item.Name, 14, bold: true, wrap: true),
        Ui.Text($"Dimensione: {(item.Size is { } size && !item.IsDirectory ? FormatSize(size) : "—")}", secondary: true),
        Ui.Text($"Modificato: {(item.Date is { } date ? FormatDate(date) : "—")}", secondary: true));

    async Task Rename(FileItem item)
    {
        var box = new TextBox { Text = item.Name, MinWidth = 320 };
        var content = Ui.Column(8, Ui.Text($"Inserisci un nuovo nome per “{item.Name}”.", wrap: true), box);
        box.Loaded += (_, _) =>
        {
            // The extension is left out of the selection, so only the name changes.
            var dot = item.IsDirectory ? -1 : item.Name.LastIndexOf('.');
            box.Focus(FocusState.Programmatic);
            box.Select(0, dot > 0 ? dot : item.Name.Length);
        };
        var dialog = new ContentDialog
        {
            Title = "Rinomina", PrimaryButtonText = "Rinomina", CloseButtonText = "Annulla",
            DefaultButton = ContentDialogButton.Primary, Content = content,
        };
        if (await window.Dialogs.Show(dialog) != ContentDialogResult.Primary) return;
        var name = box.Text.Trim();
        if (name == "" || name == item.Name) return;
        var renamed = await store.Engine.Ask("files.rename", new JsonObject { ["path"] = item.Path, ["name"] = name });
        await Reload();
        Highlight(renamed.Text("path"));
    }

    /// The engine has no name to give: it makes a new item, then the user names it.
    async Task NewItem(bool isFolder, string parent)
    {
        if (root == null) return;
        var made = await store.Engine.Ask(isFolder ? "files.newFolder" : "files.newFile", new JsonObject { ["folder"] = parent });
        var path = made.Text("path");
        expanded.Add(parent);
        await Reload();
        Highlight(path);
        await Rename(new FileItem(path, Path.GetFileName(path), isFolder, null, null));
    }

    async Task Paste(string folder)
    {
        if (root == null) return;
        var content = Clipboard.GetContent();
        if (!content.Contains(StandardDataFormats.StorageItems)) return;
        var paths = (await content.GetStorageItemsAsync()).Select(i => i.Path).ToList();
        await Send("files.copy", paths, folder);
        await Reload();
    }

    async Task Duplicate(IReadOnlyList<FileItem> items)
    {
        foreach (var group in items.GroupBy(i => Path.GetDirectoryName(i.Path) ?? ""))
            await Send("files.copy", group.Select(i => i.Path).ToList(), group.Key);
        await Reload();
    }

    async Task Trash(IReadOnlyList<FileItem> items)
    {
        if (items.Count == 0) return;
        // Shows Windows' own question when an item cannot go to the bin; false if the user stopped it.
        RecycleBin.Move(WinRT.Interop.WindowNative.GetWindowHandle(window), items.Select(i => i.Path));
        await Reload();
    }

    /// Moves the items dragged from this project, copies the others. Items already in the target folder are left alone.
    async Task Receive(IEnumerable<string> dropped, string project, string target)
    {
        var moved = new List<string>();
        var copied = new List<string>();
        foreach (var path in dropped)
        {
            if (!Within(project, path)) copied.Add(path);
            // A folder cannot go into itself, and an item already there stays.
            else if (!SameFolder(Path.GetDirectoryName(path) ?? "", target) && !Within(path, target)) moved.Add(path);
        }
        await Send("files.move", moved, target);
        await Send("files.copy", copied, target);
        await Reload();
    }

    async Task Send(string method, IEnumerable<string> paths, string folder)
    {
        var items = paths.ToList();
        if (items.Count == 0) return;
        await store.Engine.Ask(method, new JsonObject { ["paths"] = items.Array(), ["folder"] = folder });
    }

    async Task CopyFiles(IReadOnlyList<FileItem> items)
    {
        var package = new DataPackage { RequestedOperation = DataPackageOperation.Copy };
        package.SetStorageItems(await ToStorageItems(items.Select(i => i.Path)));
        Clipboard.SetContent(package);
    }

    static bool ClipboardHasFiles() => Clipboard.GetContent().Contains(StandardDataFormats.StorageItems);

    static async Task<List<Windows.Storage.IStorageItem>> ToStorageItems(IEnumerable<string> paths)
    {
        var items = new List<Windows.Storage.IStorageItem>();
        foreach (var path in paths)
        {
            if (Directory.Exists(path)) items.Add(await Windows.Storage.StorageFolder.GetFolderFromPathAsync(path));
            else items.Add(await Windows.Storage.StorageFile.GetFileFromPathAsync(path));
        }
        return items;
    }

    void StartDrag(object sender, DragItemsStartingEventArgs e)
    {
        isDraggingOwn = true;
        var paths = e.Items.OfType<Row>().Select(r => r.Item.Path).ToList();
        e.Data.RequestedOperation = DataPackageOperation.Copy | DataPackageOperation.Move;
        // The items are only built when the other app asks for them.
        e.Data.SetDataProvider(StandardDataFormats.StorageItems, async request =>
        {
            var deferral = request.GetDeferral();
            try { request.SetData(await ToStorageItems(paths)); }
            catch (Exception ex) { Log.Write(ex); }
            finally { deferral.Complete(); }
        });
    }

    /// Path comparisons ignore case and end with a separator, so "C:\ab" is not inside "C:\a".
    static bool Within(string folder, string path) => WithSeparator(path).StartsWith(WithSeparator(folder), StringComparison.OrdinalIgnoreCase);

    static bool SameFolder(string a, string b) => string.Equals(WithSeparator(a), WithSeparator(b), StringComparison.OrdinalIgnoreCase);

    static string WithSeparator(string path) => path.TrimEnd('\\') + '\\';

    // Formats

    static double? Optional(JsonObject o, string name) => o[name] is JsonValue v && v.TryGetValue(out double d) ? d : null;

    /// As ByteCountFormatter ".file" on the Mac: decimal units up to TB, one decimal at most, in the language of the system.
    static string FormatSize(double bytes)
    {
        if (bytes == 0) return "Zero KB";
        if (bytes < 1000) return $"{bytes:0} byte";
        // The same decimals as the Mac: none for KB, one for MB, two from GB up.
        (string Name, string Format)[] units = [("KB", "0"), ("MB", "0.#"), ("GB", "0.##"), ("TB", "0.##")];
        var value = bytes / 1000;
        var unit = 0;
        // What would be rounded to 1000 moves to the next unit.
        while (unit < units.Length - 1 && Math.Round(value, unit, MidpointRounding.AwayFromZero) >= 1000)
        {
            value /= 1000;
            unit++;
        }
        return $"{value.ToString(units[unit].Format, CultureInfo.CurrentCulture)} {units[unit].Name}";
    }

    /// "27 dic 2026, 02:07": the date and the short time, as the Mac.
    static string FormatDate(double milliseconds) =>
        DateTimeOffset.FromUnixTimeMilliseconds((long)milliseconds).LocalDateTime.ToString("d MMM yyyy, HH:mm", CultureInfo.CurrentCulture);
}
