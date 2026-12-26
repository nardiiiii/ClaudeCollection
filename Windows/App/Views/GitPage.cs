using System.Collections.ObjectModel;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Shapes = Microsoft.UI.Xaml.Shapes;

namespace ClaudeCollection.Views;

/// The Git view of a project. It only reads: the graph on the left, from the changes not in a commit yet down to the
/// first commit; what is in the selected step on the right.
sealed partial class GitPage : Grid
{
    const int Columns = 8, Step = 12, RowHeight = 42, BigChange = 200, OlderNear = 50;
    static readonly FontFamily mono = new("Cascadia Mono, Consolas");
    static readonly (string Group, string Title)[] groups =
        [("conflicted", "In conflitto"), ("staged", "Pronte per il commit"), ("unstaged", "Non pronte")];
    /// One brush per lane, created once, on the thread of the interface.
    static Brush[]? lanes;

    sealed record Heading(string Text)
    {
        public override string ToString() => Text;
    }

    /// A file of the changes or of a commit.
    sealed record FileRow(string Id, string Group, string Path, string Name, string Folder, string? OldPath, string Kind,
        int? Added, int? Removed, bool IsBinary, bool IsOutside, string? FullPath)
    {
        public static FileRow Read(JsonObject o) => new(o.Text("id"), o.Text("group"), o.Text("path"), o.Text("name"), o.Text("folder"),
            OptionalText(o, "oldPath"), o.Text("kind"), OptionalCount(o, "added"), OptionalCount(o, "removed"),
            o.Flag("isBinary"), o.Flag("isOutside"), OptionalText(o, "fullPath"));

        /// What Windows reads aloud.
        public override string ToString() => Path;
    }

    readonly MainWindow window;
    /// What was last drawn of each part of the state: a part is redrawn only when it differs.
    readonly Dictionary<string, string> shown = [];
    ObservableCollection<GitRow>? rows;
    List<FileRow> fileRows = [];
    ObservableCollection<object> fileItems = [];
    /// The step whose files are listed, and the project whose graph is.
    string? filesOf, graphOf;
    bool isUpdating;
    int olderAsked = -1;
    string commitId = "";
    string? fullPath;

    // Not ready yet, or no repository.
    readonly StackPanel state = Ui.Column(12);
    readonly ProgressRing stateRing = new() { Width = 28, Height = 28 };
    readonly TextBlock stateTitle = Ui.Text("", 16, bold: true, wrap: true);
    readonly TextBlock stateDetail = Ui.Text("", secondary: true, wrap: true);
    readonly Button retry;

    // Ready: the bar above, then the graph and the details.
    readonly Grid body = Ui.Rows(Ui.Fit, Ui.Rest);
    readonly StackPanel barInfo = Ui.Row(14);
    readonly ComboBox branches = new()
    {
        ItemsSource = new List<string> { "Tutti i rami", "Solo ramo attivo" }, MinWidth = 160, VerticalAlignment = VerticalAlignment.Center,
    };
    readonly ListView commits;
    readonly StackPanel emptyPanel = Ui.Column(8);
    readonly ProgressRing emptyRing = new() { Width = 24, Height = 24 };
    readonly TextBlock emptyText = Ui.Text("", secondary: true, wrap: true);
    readonly StackPanel footer = Ui.Column(4);
    readonly ProgressRing footerRing = new() { Width = 16, Height = 16 };
    readonly TextBlock footerText = Ui.Text("", 12, secondary: true, wrap: true);

    readonly StackPanel commitHeader = Ui.Column(6);
    readonly TextBlock commitMessage = Ui.Text("", 14, wrap: true);
    readonly TextBlock commitMerge = Ui.Text("", 12, secondary: true, wrap: true);
    readonly TextBlock commitMeta = Ui.Text("", 12, secondary: true, wrap: true);
    readonly TextBlock commitIdText = Ui.Text("", 12, secondary: true);
    readonly ListView files;
    readonly StackPanel topStatus = Ui.Column(8);
    readonly ProgressRing topRing = new() { Width = 28, Height = 28 };
    readonly TextBlock topTitle = Ui.Text("", 16, bold: true, wrap: true);
    readonly TextBlock topText = Ui.Text("", secondary: true, wrap: true);

    readonly Grid pane = Ui.Rows(Ui.Fit, Ui.Rest);
    readonly TextBlock pathText = Ui.Text("", 12);
    readonly Button reveal;
    readonly Button copyPath;
    readonly StackPanel notice = Ui.Row(6);
    readonly DiffList diffList;
    readonly TextBlock contentText = Ui.Text("", secondary: true, wrap: true);
    readonly ProgressRing contentRing = new() { Width = 28, Height = 28 };

    public GitPage(MainWindow window)
    {
        this.window = window;
        lanes ??= new Brush[]
        {
            Solid(0, 120, 212), Solid(224, 122, 32), Solid(46, 160, 67), Solid(136, 84, 208),
            Solid(214, 64, 128), Solid(0, 150, 136), Solid(141, 110, 99), Solid(63, 81, 181),
        };

        commits = new ListView { SelectionMode = ListViewSelectionMode.Single, Padding = new Thickness(0), ItemTemplate = RowTemplate() };
        commits.ContainerContentChanging += FillRow;
        commits.SelectionChanged += (_, _) =>
        {
            // Only a click asks: the list follows the state without asking again.
            if (!isUpdating && commits.SelectedItem is GitRow row && row.Id != Fields.Text("selectedCommit"))
                Send("git.select", new() { ["commit"] = row.Id });
        };

        files = new ListView { SelectionMode = ListViewSelectionMode.Single, Padding = new Thickness(0), ItemTemplate = RowTemplate() };
        files.ContainerContentChanging += FillFile;
        files.SelectionChanged += (_, _) =>
        {
            if (isUpdating || files.SelectedItem is not FileRow file) return;
            var uncommitted = InUncommitted;
            if (file.Id != Fields.Text(uncommitted ? "selectedChange" : "selectedFile"))
                Send("git.select", new() { [uncommitted ? "change" : "file"] = file.Id });
        };

        // The mark of the selection would cover the dots of the graph and the icons of the files.
        foreach (var list in new[] { commits, files }) list.Resources["ListViewItemSelectionIndicatorVisualEnabled"] = false;

        diffList = new DiffList(window);
        retry = Ui.Button("Riprova", () => Send("git.refresh"));
        reveal = Ui.IconButton(Icons.Folder, "Mostra in Esplora file", () => { if (fullPath is { } path) Ui.Reveal(path); }, 12);
        copyPath = Ui.IconButton(Icons.Copy, "Copia percorso", () => { if (fullPath is { } path) Ui.Copy(path); }, 12);
        branches.SelectionChanged += (_, _) =>
        {
            if (!isUpdating) Send("git.setAllBranches", new() { ["value"] = branches.SelectedIndex == 0 });
        };

        // Not ready.
        stateRing.IsActive = true;
        state.MaxWidth = 420;
        state.Margin = new Thickness(24);
        state.HorizontalAlignment = HorizontalAlignment.Center;
        state.VerticalAlignment = VerticalAlignment.Center;
        state.Children.Add(stateRing);
        state.Children.Add(stateTitle);
        state.Children.Add(stateDetail);
        state.Children.Add(retry);

        // Left: the graph, with what is shown while there are no rows.
        commitIdText.FontFamily = mono;
        commitIdText.IsTextSelectionEnabled = true;
        commitMessage.IsTextSelectionEnabled = true;
        commitMeta.IsTextSelectionEnabled = true;
        commitHeader.Margin = new Thickness(12, 10, 12, 4);
        commitHeader.Children.Add(new ScrollViewer { MaxHeight = 160, Content = commitMessage });
        commitHeader.Children.Add(commitMerge);
        commitHeader.Children.Add(commitMeta);
        commitHeader.Children.Add(Ui.Row(4, commitIdText, Ui.IconButton(Icons.Copy, "Copia identificativo", () => Ui.Copy(commitId), 12)));

        emptyPanel.Children.Add(emptyRing);
        emptyPanel.Children.Add(emptyText);
        emptyPanel.Margin = new Thickness(24);
        footer.Children.Add(footerRing);
        footer.Children.Add(footerText);
        footer.Margin = new Thickness(12, 6, 12, 6);
        var left = Ui.Rows(Ui.Rest, Ui.Fit);
        left.Children.Add(commits);
        left.Children.Add(emptyPanel);
        left.Children.Add(footer.At(1));

        // Right, top: the changes, or the commit with its files. Bottom: what is in the selected file.
        topStatus.Children.Add(topRing);
        topStatus.Children.Add(topTitle);
        topStatus.Children.Add(topText);
        topStatus.Margin = new Thickness(24);
        topStatus.HorizontalAlignment = HorizontalAlignment.Center;
        topStatus.VerticalAlignment = VerticalAlignment.Center;
        var top = Ui.Rows(Ui.Fit, Ui.Rest);
        top.Children.Add(commitHeader);
        top.Children.Add(files.At(1));
        top.Children.Add(topStatus.At(1));

        pathText.IsTextSelectionEnabled = true;
        var header = Ui.Columns(Ui.Rest, Ui.Fit);
        header.Padding = new Thickness(12, 8, 12, 8);
        header.Children.Add(pathText);
        header.Children.Add(Ui.Row(4, reveal, copyPath).At(0, 1));
        var warning = Ui.Icon(Icons.Warning, 13);
        warning.Foreground = Ui.Orange();
        var conflict = Ui.Text("Il file ha parti in conflitto, tra i segni <<<<<<< e >>>>>>>.", 13);
        conflict.Foreground = Ui.Orange();
        notice.Children.Add(warning);
        notice.Children.Add(conflict);
        notice.Margin = new Thickness(12, 8, 12, 8);
        contentText.HorizontalAlignment = HorizontalAlignment.Center;
        contentText.Margin = new Thickness(24);
        contentRing.HorizontalAlignment = HorizontalAlignment.Center;
        contentRing.VerticalAlignment = VerticalAlignment.Center;
        var bodyArea = Ui.Rows(Ui.Fit, Ui.Rest);
        bodyArea.Children.Add(notice);
        bodyArea.Children.Add(diffList.At(1));
        bodyArea.Children.Add(contentText.At(1));
        bodyArea.Children.Add(contentRing.At(1));
        pane.Children.Add(header);
        pane.Children.Add(bodyArea.At(1));

        var right = Ui.Rows(Ui.Rest, Ui.Rest);
        right.BorderBrush = pane.BorderBrush = Ui.Tint(50);
        right.BorderThickness = new Thickness(1, 0, 0, 0);
        pane.BorderThickness = new Thickness(0, 1, 0, 0);
        right.Children.Add(top.At(0));
        right.Children.Add(pane.At(1));

        var main = new Grid();
        main.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(360), MinWidth = 250 });
        main.ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Rest });
        main.Children.Add(left);
        main.Children.Add(right.At(0, 1));

        var bar = Ui.Columns(Ui.Rest, Ui.Fit);
        bar.Padding = new Thickness(20, 9, 20, 9);
        bar.Children.Add(barInfo);
        bar.Children.Add(branches.At(0, 1));
        body.Children.Add(bar);
        body.Children.Add(main.At(1));

        Children.Add(state);
        Children.Add(body);

        window.Store.Git.Changed += () => { if (Visibility == Visibility.Visible) Render(); };
        window.Store.Git.RowsChanged += index => { if (Visibility == Visibility.Visible) ReplaceRows(index); };
    }

    JsonObject Fields => window.Store.Git.Fields;
    bool InUncommitted => Fields.Text("selectedCommit") == GitRow.Uncommitted;

    /// Called by the window after it has asked the engine for the state: draws all of it.
    public void Show()
    {
        shown.Clear();
        olderAsked = -1;
        ReplaceRows(0);
        Render();
    }

    void Render()
    {
        var f = Fields;
        var ready = f.Text("phase") == "ready";
        state.Visibility = ready ? Visibility.Collapsed : Visibility.Visible;
        body.Visibility = ready ? Visibility.Visible : Visibility.Collapsed;
        if (!ready)
        {
            ShowState(f);
            return;
        }

        if (Differs("bar", BarKey(f))) ShowBar(f);
        isUpdating = true;
        branches.SelectedIndex = f.Flag("allBranches") ? 0 : 1;
        isUpdating = false;
        if (Differs("rows", $"{Child(f, "head").Text("commit")}\n{f.Number("fileCount")}")) RefreshVisibleRows();
        ShowHistory(f);

        var selected = f.Text("selectedCommit");
        var uncommitted = selected == GitRow.Uncommitted;
        var showsCommit = selected != "" && !uncommitted && f["commit"] is JsonObject;
        if (Differs("list", (uncommitted ? "U" : "C") + Raw(f, uncommitted ? "changes" : "commit"))) RebuildFiles(f, uncommitted);
        commitHeader.Visibility = showsCommit ? Visibility.Visible : Visibility.Collapsed;
        var listed = uncommitted || showsCommit;
        files.Visibility = listed ? Visibility.Visible : Visibility.Collapsed;
        topStatus.Visibility = listed ? Visibility.Collapsed : Visibility.Visible;
        if (!listed) ShowTopStatus(f, selected);
        SyncFileSelection();
        SyncGraphSelection(commits.SelectedIndex);

        var fileId = uncommitted ? f.Text("selectedChange") : f.Text("selectedFile");
        var content = f[uncommitted ? "changeContent" : "fileContent"] as JsonObject;
        if (Differs("content", fileId + "\n" + (content?.ToJsonString() ?? ""))) ShowPane(fileId, content);
    }

    void ShowState(JsonObject f)
    {
        var loading = f.Text("phase") == "loading";
        var error = Child(f, "error");
        stateRing.IsActive = loading;
        stateRing.Visibility = loading ? Visibility.Visible : Visibility.Collapsed;
        stateTitle.Text = loading ? "" : error.Flag("isNoRepository") ? "Nessun repository Git" : "Git non disponibile";
        stateTitle.Visibility = loading ? Visibility.Collapsed : Visibility.Visible;
        stateDetail.Text = loading ? "" : error.Text("text");
        stateDetail.Visibility = stateDetail.Text == "" ? Visibility.Collapsed : Visibility.Visible;
        retry.Visibility = loading ? Visibility.Collapsed : Visibility.Visible;
    }

    void ShowBar(JsonObject f)
    {
        barInfo.Children.Clear();
        if (f["head"] is JsonObject head)
        {
            barInfo.Children.Add(head.Text("kind") == "detached"
                ? Label($"Nessun ramo attivo, fermo sul commit {Short(head.Text("commit"))}")
                : Label(head.Text("name"), bold: true));
        }
        if (f["upstream"] is JsonObject upstream)
        {
            var name = upstream.Text("name");
            var tip = $"Confronto con {name}, secondo l'ultimo stato noto su questo computer: l'app non contatta il server.";
            if (OptionalCount(upstream, "ahead") is { } ahead && OptionalCount(upstream, "behind") is { } behind)
            {
                if (ahead == 0 && behind == 0) barInfo.Children.Add(Label("Allineato", tip, secondary: true));
                if (ahead > 0) barInfo.Children.Add(Label($"{ahead} da inviare", tip, secondary: true));
                if (behind > 0) barInfo.Children.Add(Label($"{behind} da ricevere", tip, secondary: true));
            }
            else barInfo.Children.Add(Label("Ramo remoto assente", $"{name} non esiste più su questo computer.", secondary: true));
        }
        var operation = f.Text("operation");
        if (operation != "") barInfo.Children.Add(Label($"{operation} da concludere", color: Ui.Orange()));
        var problem = f.Text("problem");
        if (problem != "") barInfo.Children.Add(Label("Non aggiornato", problem, secondary: true));
        if (f.Flag("isInside") && f["repository"] is JsonObject repository)
            barInfo.Children.Add(Label(repository.Text("name"), $"Il progetto fa parte del repository {repository.Text("root")}", secondary: true));
    }

    void ShowHistory(JsonObject f)
    {
        var history = Child(f, "history");
        var loaded = history.Flag("isLoaded");
        var hasOlder = history.Flag("hasOlder");
        var problem = history.Text("problem");
        var shallow = Child(f, "repository").Flag("isShallow");
        emptyPanel.Visibility = window.Store.Git.Rows.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        emptyRing.IsActive = !loaded;
        emptyRing.Visibility = loaded ? Visibility.Collapsed : Visibility.Visible;
        emptyText.Text = problem != "" ? "Cronologia non disponibile" : "Nessun commit";
        emptyText.Visibility = loaded ? Visibility.Visible : Visibility.Collapsed;
        footerText.Text = problem != "" ? problem
            : loaded && !hasOlder && shallow ? "La cronologia si ferma qui perché il repository è stato scaricato solo in parte."
            : "";
        footerText.Visibility = footerText.Text == "" ? Visibility.Collapsed : Visibility.Visible;
        var count = window.Store.Git.Rows.Count;
        var loading = problem == "" && count > 0 && (!loaded || hasOlder && olderAsked == count);
        footerRing.IsActive = loading;
        footerRing.Visibility = loading ? Visibility.Visible : Visibility.Collapsed;
    }

    void ShowTopStatus(JsonObject f, string selected)
    {
        var problem = f.Text("commitProblem");
        var none = selected == "";
        var failed = !none && problem != "";
        topRing.IsActive = !none && !failed;
        topRing.Visibility = topRing.IsActive ? Visibility.Visible : Visibility.Collapsed;
        topTitle.Text = failed ? "Commit non leggibile" : "";
        topTitle.Visibility = failed ? Visibility.Visible : Visibility.Collapsed;
        topText.Text = none ? "Scegli un passo del grafo per vederne il contenuto." : failed ? problem : "";
        topText.Visibility = topText.Text == "" ? Visibility.Collapsed : Visibility.Visible;
    }

    /// Fills the header of a commit; the file list is rebuilt with it.
    void ShowCommit(JsonObject c)
    {
        commitId = c.Text("id");
        commitIdText.Text = commitId;
        var message = c.Text("message");
        commitMessage.Text = message == "" ? "Senza messaggio" : message;
        var parents = c.Texts("parents").ToList();
        commitMerge.Text = c.Flag("isMerge") && parents.Count > 0
            ? $"Commit di unione: le modifiche sono rispetto al ramo che l'ha ricevuta ({Short(parents[0])})."
            : "";
        commitMerge.Visibility = commitMerge.Text == "" ? Visibility.Collapsed : Visibility.Visible;
        var date = Local(c.Number("date"));
        commitMeta.Text = $"{c.Text("author")} <{c.Text("email")}>, {date:D}, {date:t}";
    }

    void RebuildFiles(JsonObject f, bool uncommitted)
    {
        var items = new List<object>();
        if (uncommitted)
        {
            var changes = f.List("changes").Select(FileRow.Read).ToList();
            foreach (var (group, title) in groups)
            {
                var part = changes.Where(c => c.Group == group).ToList();
                if (part.Count == 0) continue;
                items.Add(new Heading($"{title} ({part.Count})"));
                items.AddRange(part);
            }
            items.AddRange(changes.Where(c => groups.All(g => g.Group != c.Group)));
            fileRows = changes;
        }
        else if (f["commit"] is JsonObject commit)
        {
            ShowCommit(commit);
            fileRows = commit.List("files").Select(FileRow.Read).ToList();
            items.Add(new Heading(fileRows.Count == 0 ? "Nessun file cambiato" : $"File cambiati ({fileRows.Count})"));
            items.AddRange(fileRows);
        }
        else fileRows = [];
        var step = window.Store.Git.Path + "\n" + f.Text("selectedCommit");
        isUpdating = true;
        // The same step again, with other counts or a few other files: the list keeps its place.
        var differences = items.Where((item, i) => i >= fileItems.Count || !item.Equals(fileItems[i])).Count() + Math.Max(0, fileItems.Count - items.Count);
        if (step == filesOf && differences <= BigChange)
        {
            for (var i = 0; i < items.Count; i++)
            {
                if (i >= fileItems.Count) fileItems.Add(items[i]);
                else if (!items[i].Equals(fileItems[i])) fileItems[i] = items[i];
            }
            while (fileItems.Count > items.Count) fileItems.RemoveAt(fileItems.Count - 1);
        }
        else files.ItemsSource = fileItems = new(items);
        filesOf = step;
        isUpdating = false;
    }

    void ShowPane(string fileId, JsonObject? content)
    {
        var file = fileId == "" ? null : fileRows.FirstOrDefault(r => r.Id == fileId);
        pane.Visibility = file != null && content != null ? Visibility.Visible : Visibility.Collapsed;
        if (file == null || content == null) return;
        pathText.Text = file.Path;
        ToolTipService.SetToolTip(pathText, file.Path);
        fullPath = file.FullPath;
        var openable = fullPath != null ? Visibility.Visible : Visibility.Collapsed;
        reveal.Visibility = openable;
        copyPath.Visibility = openable;
        ShowContent(content);
    }

    void ShowContent(JsonObject content)
    {
        var kind = content.Text("kind");
        var hasDiff = kind is "diff" or "conflict";
        notice.Visibility = kind == "conflict" ? Visibility.Visible : Visibility.Collapsed;
        contentRing.IsActive = kind == "loading";
        contentRing.Visibility = kind == "loading" ? Visibility.Visible : Visibility.Collapsed;
        diffList.Visibility = hasDiff ? Visibility.Visible : Visibility.Collapsed;
        contentText.Text = kind == "message" ? content.Text("text") : "";
        contentText.Visibility = kind == "message" ? Visibility.Visible : Visibility.Collapsed;
        if (hasDiff) diffList.Show(content["diff"] as JsonObject);
    }

    /// Brings the list up to date from position `from` on. Few rows change in place; many replace the whole source.
    void ReplaceRows(int from)
    {
        var all = window.Store.Git.Rows;
        var hint = commits.SelectedIndex;
        isUpdating = true;
        var changed = Math.Max(all.Count, rows?.Count ?? 0) - from;
        if (rows is { } mirror && changed <= BigChange)
        {
            for (var i = from; i < all.Count; i++)
            {
                if (i >= mirror.Count) mirror.Add(all[i]);
                else if (!ReferenceEquals(mirror[i], all[i])) mirror[i] = all[i];
            }
            while (mirror.Count > all.Count) mirror.RemoveAt(mirror.Count - 1);
        }
        else
        {
            // One event per row would be slow with thousands: the source is replaced, and the list keeps its place.
            var first = Store.Same(graphOf, window.Store.Git.Path) ? FirstVisible() : 0;
            rows = changed > BigChange ? null : new ObservableCollection<GitRow>(all);
            commits.ItemsSource = (object?)rows ?? all.ToList();
            if (first > 0 && first < all.Count)
            {
                var target = all[first];
                commits.DispatcherQueue.TryEnqueue(() => commits.ScrollIntoView(target, ScrollIntoViewAlignment.Leading));
            }
        }
        isUpdating = false;
        graphOf = window.Store.Git.Path;
        SyncGraphSelection(hint);
        ShowHistory(Fields);
    }

    /// The current commit and the number of changed files are drawn in rows that are otherwise the same.
    void RefreshVisibleRows()
    {
        if (commits.ItemsPanelRoot is not { } panel) return;
        foreach (var item in panel.Children.OfType<ListViewItem>())
        {
            if (item is { Content: GitRow row, ContentTemplateRoot: Grid cell }) FillRow(cell, item, row);
        }
    }

    /// The selection follows the state. The row is looked up only when it is not already the right one.
    void SyncGraphSelection(int hint)
    {
        var wanted = Fields.Text("selectedCommit");
        if (commits.SelectedItem is GitRow current && current.Id == wanted) return;
        var all = window.Store.Git.Rows;
        isUpdating = true;
        if (hint >= 0 && hint < all.Count && all[hint].Id == wanted) commits.SelectedIndex = hint;
        else commits.SelectedItem = wanted == "" ? null : all.FirstOrDefault(r => r.Id == wanted);
        isUpdating = false;
    }

    void SyncFileSelection()
    {
        var wanted = Fields.Text(InUncommitted ? "selectedChange" : "selectedFile");
        if (files.SelectedItem is FileRow current && current.Id == wanted) return;
        isUpdating = true;
        files.SelectedItem = wanted == "" ? null : fileRows.FirstOrDefault(r => r.Id == wanted);
        isUpdating = false;
    }

    int FirstVisible() => Scroller(commits) is { } scroller ? (int)(scroller.VerticalOffset / RowHeight) : 0;

    static ScrollViewer? Scroller(DependencyObject parent)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
        {
            var child = VisualTreeHelper.GetChild(parent, i);
            if (child is ScrollViewer scroller) return scroller;
            if (Scroller(child) is { } inside) return inside;
        }
        return null;
    }

    /// Asks for older commits once for each length of the list, when one of the last rows is built.
    void AskOlderIfNeeded()
    {
        var count = window.Store.Git.Rows.Count;
        if (olderAsked == count || !Child(Fields, "history").Flag("hasOlder")) return;
        olderAsked = count;
        Send("git.older");
        ShowHistory(Fields);
    }

    void Send(string method, JsonObject? parameters = null) =>
        window.Dialogs.Run(async () => { await window.Store.Engine.Ask(method, parameters); });

    /// Whether a part of the state differs from the one last drawn; the new one is remembered.
    bool Differs(string key, string value)
    {
        if (shown.TryGetValue(key, out var old) && old == value) return false;
        shown[key] = value;
        return true;
    }

    static string BarKey(JsonObject f) =>
        $"{Raw(f, "head")}\n{Raw(f, "upstream")}\n{f.Text("operation")}\n{f.Text("problem")}\n{Raw(f, "repository")}\n{f.Flag("isInside")}";

    static JsonObject Child(JsonObject o, string name) => o[name] as JsonObject ?? [];
    static string Raw(JsonObject o, string name) => o[name]?.ToJsonString() ?? "";
    static string? OptionalText(JsonObject o, string name) => o[name] is JsonValue v && v.TryGetValue(out string? text) ? text : null;
    static int? OptionalCount(JsonObject o, string name) => o[name] is JsonValue v && v.TryGetValue(out double number) ? (int)number : null;
    static string Short(string id) => id.Length > 7 ? id[..7] : id;
    static DateTime Local(double milliseconds) => DateTimeOffset.FromUnixTimeMilliseconds((long)milliseconds).LocalDateTime;

    void FillRow(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        if (e.InRecycleQueue || e.Item is not GitRow row) { cell.Children.Clear(); return; }
        e.Handled = true;
        FillRow(cell, e.ItemContainer, row);
        if (e.ItemIndex >= window.Store.Git.Rows.Count - OlderNear) AskOlderIfNeeded();
    }

    void FillRow(Grid cell, SelectorItem item, GitRow row)
    {
        cell.Children.Clear();
        cell.ColumnDefinitions.Clear();
        item.ContextFlyout = null;
        Reset(item);
        cell.Height = RowHeight;
        cell.Padding = new Thickness(8, 0, 8, 0);
        var isCurrent = !row.IsUncommitted && row.Id == Child(Fields, "head").Text("commit");
        var graph = GraphCanvas(row, isCurrent, row.IsUncommitted);
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(graph.Width) });
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Rest });
        cell.Children.Add(graph);
        if (row.IsUncommitted)
        {
            var count = (int)Fields.Number("fileCount");
            cell.Children.Add(Ui.Column(2, Ui.Text("Modifiche in corso", 13, bold: true),
                Ui.Text(count == 1 ? "1 file non ancora in un commit" : $"{count} file non ancora in un commit", 12, secondary: true)).At(0, 1));
            ToolTipService.SetToolTip(cell, null);
            return;
        }
        cell.Children.Add(CommitText(row, isCurrent).At(0, 1));
        ToolTipService.SetToolTip(cell, row.Subject);
        var menu = new MenuFlyout();
        menu.Items.Add(Ui.Item("Copia identificativo", () => Ui.Copy(row.Id), Icons.Copy));
        item.ContextFlyout = menu;
    }

    void FillFile(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        cell.Children.Clear();
        cell.ColumnDefinitions.Clear();
        e.ItemContainer.ContextFlyout = null;
        if (e.InRecycleQueue) return;
        switch (e.Item)
        {
            case Heading heading:
                e.Handled = true;
                Reset(e.ItemContainer, clickable: false);
                var title = Ui.Text(heading.Text, 12, secondary: true, bold: true);
                title.Margin = new Thickness(0, 10, 0, 4);
                cell.Padding = new Thickness(12, 0, 12, 0);
                cell.Children.Add(title);
                break;
            case FileRow file:
                e.Handled = true;
                Reset(e.ItemContainer);
                FillFileRow(cell, e.ItemContainer, file);
                break;
        }
    }

    static void FillFileRow(Grid cell, SelectorItem item, FileRow file)
    {
        cell.Padding = new Thickness(12, 3, 16, 3);
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Fit });
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Rest });
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Fit });

        var icon = Ui.Icon(KindIcon(file.Kind), 14);
        icon.Margin = new Thickness(0, 0, 10, 0);
        if (KindBrush(file.Kind) is { } brush) icon.Foreground = brush;
        ToolTipService.SetToolTip(icon, KindName(file.Kind));
        cell.Children.Add(icon);

        var names = Ui.Column(1, Ui.Text(file.Name));
        var place = file.OldPath is { } old ? $"da {old}" : file.Folder;
        if (place != "") names.Children.Add(Ui.Text(place, 12, secondary: true));
        cell.Children.Add(names.At(0, 1));

        var side = Ui.Row(8);
        if (file.IsOutside)
        {
            var outside = Ui.Icon(Icons.Open, 12);
            ToolTipService.SetToolTip(outside, "Fuori dalla cartella del progetto");
            side.Children.Add(outside);
        }
        if (file.IsBinary) side.Children.Add(Ui.Text("Binario", 12, secondary: true));
        else if (file.Added is { } added && file.Removed is { } removed && (added > 0 || removed > 0))
        {
            var plus = Ui.Text($"+{added}", 12);
            plus.Foreground = Ui.Green();
            var minus = Ui.Text($"\u2212{removed}", 12);
            minus.Foreground = Ui.Red();
            side.Children.Add(plus);
            side.Children.Add(minus);
        }
        cell.Children.Add(side.At(0, 2));
        ToolTipService.SetToolTip(cell, file.Path);

        // Only a file that still exists on disk can be shown.
        if (file.FullPath is { } full)
        {
            var menu = new MenuFlyout();
            menu.Items.Add(Ui.Item("Mostra in Esplora file", () => Ui.Reveal(full), Icons.Folder));
            menu.Items.Add(Ui.Item("Copia percorso", () => Ui.Copy(full), Icons.Copy));
            item.ContextFlyout = menu;
        }
    }

    static void Reset(SelectorItem item, bool clickable = true)
    {
        item.MinHeight = 0;
        item.Padding = new Thickness(0);
        item.Margin = new Thickness(0);
        item.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        item.IsHitTestVisible = clickable;
    }

    static string KindIcon(string kind) => kind switch
    {
        "added" => Icons.Add,
        "deleted" => Icons.Remove,
        "renamed" => Icons.Rename,
        "conflicted" => Icons.Warning,
        "permissions" => Icons.Lock,
        "submodule" or "nestedRepository" => Icons.Package,
        _ => Icons.Edit,
    };

    static string KindName(string kind) => kind switch
    {
        "added" => "Nuovo",
        "modified" => "Modificato",
        "deleted" => "Eliminato",
        "renamed" => "Rinominato",
        "conflicted" => "In conflitto",
        "permissions" => "Solo permessi cambiati",
        "submodule" => "Sottomodulo",
        "nestedRepository" => "Altro repository",
        _ => kind,
    };

    static Brush? KindBrush(string kind) => kind switch
    {
        "added" => Ui.Green(),
        "deleted" => Ui.Red(),
        "conflicted" => Ui.Orange(),
        _ => null,
    };

    static TextBlock Label(string text, string? tip = null, bool bold = false, bool secondary = false, Brush? color = null)
    {
        var label = Ui.Text(text, 13, secondary, bold);
        if (color != null) label.Foreground = color;
        if (tip != null) ToolTipService.SetToolTip(label, tip);
        return label;
    }

    /// A reference of a commit: a branch, a remote branch or a tag. The active one is stronger.
    static FrameworkElement Badge(GitReference reference)
    {
        var content = Ui.Row(3);
        var glyph = reference.Kind switch { "remoteBranch" => Icons.Cloud, "tag" => Icons.Tag, _ => null };
        if (glyph != null) content.Children.Add(Ui.Icon(glyph, 10));
        content.Children.Add(Ui.Text(reference.Name, 11, bold: reference.IsCurrent));
        var badge = new Border
        {
            Child = content, Padding = new Thickness(6, 1, 6, 1), CornerRadius = new CornerRadius(9), MaxWidth = 130,
            Background = reference.IsCurrent ? Ui.Tint(60) : Ui.Tint(24),
        };
        var kind = reference.Kind switch
        {
            "remoteBranch" => "Ramo remoto: ",
            "tag" => "Tag: ",
            _ => reference.IsCurrent ? "Ramo attivo: " : "Ramo: ",
        };
        ToolTipService.SetToolTip(badge, kind + reference.Name);
        return badge;
    }

    static StackPanel CommitText(GitRow row, bool isCurrent)
    {
        var top = Ui.Columns(Ui.Fit, Ui.Rest);
        if (row.References.Count > 0) top.ColumnSpacing = 6;
        var labels = Ui.Row(4);
        foreach (var reference in row.References.Take(2)) labels.Children.Add(Badge(reference));
        if (row.References.Count > 2) labels.Children.Add(Ui.Text($"+{row.References.Count - 2}", 11, secondary: true));
        top.Children.Add(labels);
        top.Children.Add(Ui.Text(row.Subject == "" ? "Senza messaggio" : row.Subject, 13, bold: isCurrent).At(0, 1));
        var date = Local(row.Date);
        return Ui.Column(2, top, Ui.Text($"{row.Author} · {date:d} {date:t} · {Short(row.Id)}", 12, secondary: true));
    }

    /// The slice of the graph beside one row: the lines from the top and to the bottom, then the dot.
    static Canvas GraphCanvas(GitRow row, bool isCurrent, bool isHollow)
    {
        const double middle = RowHeight / 2.0;
        var canvas = new Canvas { Width = Math.Min(row.Width, Columns) * Step + 6, Height = RowHeight };
        foreach (var (fromColumn, toColumn, color) in Triples(row.Incoming))
            canvas.Children.Add(Curve(fromColumn, toColumn, color, 0, middle));
        foreach (var (fromColumn, toColumn, color) in Triples(row.Outgoing))
            canvas.Children.Add(Curve(fromColumn, toColumn, color, middle, RowHeight));

        var radius = isCurrent ? 5.5 : 4.0;
        var dot = new Shapes.Ellipse { Width = radius * 2, Height = radius * 2, StrokeThickness = 2 };
        Canvas.SetLeft(dot, X(row.Lane) - radius);
        Canvas.SetTop(dot, middle - radius);
        if (isHollow)
        {
            // Not a commit yet: an empty ring, whose inside hides the lines behind it.
            dot.Fill = Resource("ApplicationPageBackgroundThemeBrush");
            dot.Stroke = Lane(row.Color);
        }
        else
        {
            dot.Fill = Lane(row.Color);
            if (isCurrent) dot.Stroke = Resource("TextFillColorPrimaryBrush");
        }
        canvas.Children.Add(dot);
        return canvas;
    }

    static Shapes.Path Curve(int fromColumn, int toColumn, int color, double top, double bottom)
    {
        var middle = (top + bottom) / 2;
        var figure = new PathFigure { StartPoint = new(X(fromColumn), top) };
        figure.Segments.Add(new BezierSegment
        {
            Point1 = new(X(fromColumn), middle), Point2 = new(X(toColumn), middle), Point3 = new(X(toColumn), bottom),
        });
        var geometry = new PathGeometry();
        geometry.Figures.Add(figure);
        return new Shapes.Path
        {
            Data = geometry, Stroke = Lane(color), StrokeThickness = 2,
            // Lines beyond the last column run together, faded, to leave room for the titles.
            Opacity = Math.Max(fromColumn, toColumn) >= Columns ? 0.3 : 1,
        };
    }

    static IEnumerable<(int FromColumn, int ToColumn, int Color)> Triples(int[] values)
    {
        for (var i = 0; i + 2 < values.Length; i += 3) yield return (values[i], values[i + 1], values[i + 2]);
    }

    static int X(int column) => Math.Min(column, Columns - 1) * Step + Step / 2 + 3;

    static Brush Lane(int color)
    {
        var all = lanes!;
        return all[color % all.Length];
    }

    static SolidColorBrush Solid(byte red, byte green, byte blue) => new(Windows.UI.Color.FromArgb(255, red, green, blue));

    static Brush Resource(string key) => (Brush)Application.Current.Resources[key];

    static DataTemplate RowTemplate() =>
        (DataTemplate)XamlReader.Load("<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid/></DataTemplate>");
}
