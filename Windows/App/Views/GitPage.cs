using System.Collections.ObjectModel;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Shapes = Microsoft.UI.Xaml.Shapes;
using CoreVirtualKeyStates = Windows.UI.Core.CoreVirtualKeyStates;
using VirtualKey = Windows.System.VirtualKey;

namespace ClaudeCollection.Views;

/// The Git view of a project: the graph on the left, from the changes not in a commit yet down to the first commit; what is in the selected step on the right.
/// Rows, files, the bar and the repository open menus and forms (GitActions); the rules are in the engine, which the view only asks.
sealed partial class GitPage : Grid
{
    const int Columns = 8, Step = 12, RowHeight = 42, BigChange = 200, OlderNear = 50;
    static readonly FontFamily mono = new("Cascadia Mono, Consolas");
    static readonly (string Group, string Title)[] groups =
        [("conflicted", "Conflitti"), ("staged", "Staged"), ("unstaged", "Unstaged")];
    /// One brush per lane, created once, on the thread of the interface.
    static Brush[]? lanes;

    sealed record Heading(string Text)
    {
        public override string ToString() => Text;
    }

    /// A file of the changes or of a commit.
    sealed record FileRow(string Id, string Group, string Path, string Name, string Folder, string? OldPath, string Kind,
        int? Added, int? Removed, bool IsBinary, bool IsOutside, string? FullPath, bool NeedsReview)
    {
        public static FileRow Read(JsonObject o) => new(o.Text("id"), o.Text("group"), o.Text("path"), o.Text("name"), o.Text("folder"),
            OptionalText(o, "oldPath"), o.Text("kind"), OptionalCount(o, "added"), OptionalCount(o, "removed"),
            o.Flag("isBinary"), o.Flag("isOutside"), OptionalText(o, "fullPath"), o.Flag("needsReview"));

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
    /// The project whose kind is known, and whether it only holds other projects.
    string? containerOf;
    bool isContainer;

    // Ready: the bar above, then the graph and the details.
    readonly Grid body = Ui.Rows(Ui.Fit, Ui.Rest);
    readonly StackPanel barInfo = Ui.Row(14);
    readonly GitActions actions;
    readonly Button repository;
    readonly DropDownButton branches = new() { MinWidth = 160, VerticalAlignment = VerticalAlignment.Center };
    readonly TextBox graphSearch = new() { Width = 180, PlaceholderText = "Cerca nel grafo", VerticalAlignment = VerticalAlignment.Center };
    readonly TextBlock graphFound = Ui.Text("", 12, secondary: true);
    readonly Button findPrevious, findNext;
    readonly ListView commits;
    readonly StackPanel emptyPanel = Ui.Column(8);
    readonly StackPanel footer = Ui.Column(4);
    readonly ProgressRing footerRing = new() { Width = 16, Height = 16 };
    readonly TextBlock footerText = Ui.Text("", 12, secondary: true, wrap: true);

    readonly StackPanel commitHeader = Ui.Column(6);
    readonly TextBlock commitMessage = Ui.Text("", 14, wrap: true);
    readonly TextBlock commitMerge = Ui.Text("", 12, secondary: true, wrap: true);
    readonly TextBlock commitMeta = Ui.Text("", 12, secondary: true, wrap: true);
    readonly TextBlock commitIdText = Ui.Text("", 12, secondary: true);
    readonly StackPanel commitIdRow;
    readonly Button endComparison;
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
        actions = new GitActions(window);
        lanes ??= new Brush[]
        {
            Solid(0, 120, 212), Solid(224, 122, 32), Solid(46, 160, 67), Solid(136, 84, 208),
            Solid(214, 64, 128), Solid(0, 150, 136), Solid(141, 110, 99), Solid(63, 81, 181),
        };

        commits = new ListView { SelectionMode = ListViewSelectionMode.Single, Padding = new Thickness(0), ItemTemplate = RowTemplate() };
        commits.ContainerContentChanging += FillRow;
        commits.ContextRequested += CommitMenu;
        commits.SelectionChanged += (_, _) =>
        {
            // Only a click asks: the list follows the state without asking again.
            if (!isUpdating && commits.SelectedItem is GitRow row && row.Id != Fields.Text("selectedCommit"))
                Send("git.select", new() { ["commit"] = row.Id });
        };

        files = new ListView { SelectionMode = ListViewSelectionMode.Single, Padding = new Thickness(0), ItemTemplate = RowTemplate() };
        files.ContainerContentChanging += FillFile;
        files.ContextRequested += FileMenu;
        files.SelectionChanged += (_, _) =>
        {
            if (isUpdating || files.SelectedItem is not FileRow file) return;
            var uncommitted = InUncommitted;
            if (file.Id != Fields.Text(uncommitted ? "selectedChange" : "selectedFile"))
                Send("git.select", new() { [uncommitted ? "change" : "file"] = file.Id });
        };

        // The mark of the selection would cover the dots of the graph and the icons of the files.
        foreach (var list in new[] { commits, files })
        {
            list.Resources["ListViewItemSelectionIndicatorVisualEnabled"] = false;
            list.ItemContainerTransitions = []; // see Ui.Update
        }

        diffList = new DiffList(window, limit: 400);
        reveal = Ui.IconButton(Icons.Folder, "Mostra in Esplora file", () => { if (fullPath is { } path) Ui.Reveal(path); }, 12);
        copyPath = Ui.IconButton(Icons.Copy, "Copia percorso", () => { if (fullPath is { } path) Ui.Copy(path); }, 12);
        // The menu of the branches is filled each time it opens, from the state of that moment.
        var branchMenu = new MenuFlyout();
        branchMenu.Opening += (_, _) => FillBranches(branchMenu);
        branches.Flyout = branchMenu;
        repository = Ui.Button("Repository", () => Menu(repository!, null, new()));
        repository.Content = Ui.Row(6, Ui.Icon(Icons.More, 12), Ui.Text("Repository", 13));

        findPrevious = Ui.IconButton(Icons.Up, "Risultato precedente", () => Find(backwards: true, staying: false), 12);
        findNext = Ui.IconButton(Icons.Down, "Risultato successivo", () => Find(backwards: false, staying: false), 12);
        findPrevious.Visibility = findNext.Visibility = graphFound.Visibility = Visibility.Collapsed;
        graphSearch.TextChanged += (_, _) => SearchChanged();
        graphSearch.KeyDown += (_, e) =>
        {
            if (e.Key != VirtualKey.Enter) return;
            e.Handled = true;
            Find(backwards: IsDown(VirtualKey.Shift), staying: false);
        };
        endComparison = Ui.Button("Chiudi confronto", () => Send("git.endComparison"));
        endComparison.Visibility = Visibility.Collapsed;

        // Not ready.
        state.MaxWidth = 420;
        state.Margin = new Thickness(24);
        state.HorizontalAlignment = HorizontalAlignment.Center;
        state.VerticalAlignment = VerticalAlignment.Center;

        // Left: the graph, with what is shown while there are no rows.
        commitIdText.FontFamily = mono;
        commitIdText.IsTextSelectionEnabled = true;
        commitMessage.IsTextSelectionEnabled = true;
        commitMeta.IsTextSelectionEnabled = true;
        commitHeader.Margin = new Thickness(12, 10, 12, 4);
        commitHeader.Children.Add(new ScrollViewer { MaxHeight = 160, Content = commitMessage });
        commitHeader.Children.Add(commitMerge);
        commitHeader.Children.Add(commitMeta);
        commitIdRow = Ui.Row(4, commitIdText, Ui.IconButton(Icons.Copy, "Copia hash", () => Ui.Copy(commitId), 12));
        commitHeader.Children.Add(commitIdRow);
        commitHeader.Children.Add(endComparison);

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
        main.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(340), MinWidth = 250, MaxWidth = 620 });
        main.ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Rest });
        // In a narrow window the graph gives way, or nothing would be left for the details.
        main.SizeChanged += (_, e) => main.ColumnDefinitions[0].Width = new GridLength(Math.Clamp(e.NewSize.Width * 0.4, 250, 340));
        main.Children.Add(left);
        main.Children.Add(right.At(0, 1));

        var bar = Ui.Columns(Ui.Rest, Ui.Fit);
        bar.Padding = new Thickness(20, 9, 20, 9);
        bar.Children.Add(barInfo);
        bar.Children.Add(Ui.Row(8, repository, graphSearch, graphFound, findPrevious, findNext, branches).At(0, 1));
        body.Children.Add(bar);
        body.Children.Add(main.At(1));

        // Until the first state arrives the panels are empty: only the ring is shown.
        body.Visibility = Visibility.Collapsed;
        state.Children.Add(new ProgressRing { IsActive = true, Width = 28, Height = 28 });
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
        graphSearch.Text = ""; // the search is of the project on screen
        ReplaceRows(0);
        Render();
    }

    // Changes on the disk

    readonly List<FolderWatcher> watchers = [];
    /// The folders being watched, or that could not be.
    string watched = "";

    /// Follows the repository on screen and its Git folder, or the project until there is a repository.
    public void Watch()
    {
        if (Visibility != Visibility.Visible || !window.AppWindow.IsVisible) { Unwatch(); return; }
        var root = Child(Fields, "repository").Text("root");
        if (root == "") root = window.Store.Git.Path ?? "";
        var gitFolders = Fields.Texts("gitFolders").ToList();
        var wanted = string.Join('\n', gitFolders.Prepend(root));
        if (wanted == watched) return;
        Unwatch();
        watched = wanted;
        if (root == "") return;
        Add(root, null);
        foreach (var folder in gitFolders) Add(folder, IsState);

        void Add(string folder, Func<string, bool>? matters)
        {
            if (FolderWatcher.Start(folder, window.Store.GeneratedFolders, _ => Noticed(), () => { Unwatch(); Noticed(); }, matters) is { } made) watchers.Add(made);
        }
    }

    public void Unwatch()
    {
        foreach (var watcher in watchers) watcher.Dispose();
        watchers.Clear();
        watched = "";
    }

    /// Windows does not rename a folder while one inside it is watched.
    public void Release(string folder)
    {
        if (watchers.Any(w => FileActions.Within(folder, w.Folder))) Unwatch();
    }

    /// The same rule as `GitRepository.isState`.
    static bool IsState(string path)
    {
        if (path.EndsWith(".lock", StringComparison.Ordinal)) return false;
        return path.Split('\\')[0] is "HEAD" or "index" or "refs" or "packed-refs" or "MERGE_HEAD" or "CHERRY_PICK_HEAD" or "REVERT_HEAD" or "BISECT_LOG"
            or "rebase-merge" or "rebase-apply" || path == "logs\\HEAD";
    }

    async void Noticed()
    {
        try { await window.Store.Engine.Ask("git.filesChanged"); }
        catch (EngineException e) { Log.Write(e); } // nobody asked for it: no message
    }

    void Render()
    {
        Watch();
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
        TellTransferProblem(Child(f, "transfer"));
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

        // A search or a step chosen from elsewhere: the row goes into view. Not at the first draw.
        var wasRevealed = shown.ContainsKey("reveal");
        if (Differs("reveal", f.Number("reveal").ToString()) && wasRevealed) ScrollToSelected();

        var fileId = uncommitted ? f.Text("selectedChange") : f.Text("selectedFile");
        var content = f[uncommitted ? "changeContent" : "fileContent"] as JsonObject;
        if (Differs("content", fileId + "\n" + (content?.ToJsonString() ?? ""))) ShowPane(fileId, content);
    }

    void ScrollToSelected() => commits.DispatcherQueue.TryEnqueue(() =>
    {
        if (commits.SelectedItem is { } row) commits.ScrollIntoView(row, ScrollIntoViewAlignment.Default);
    });

    void ShowState(JsonObject f)
    {
        var loading = f.Text("phase") == "loading";
        var error = Child(f, "error");
        var path = window.Store.Git.Path ?? "";
        var noRepository = !loading && error.Flag("isNoRepository");
        if (noRepository && path != "" && !Store.Same(containerOf, path)) CheckContainer(path);
        var extra = noRepository && Store.Same(containerOf, path) && isContainer ? "Scegli nella barra laterale uno dei progetti che contiene." : "";
        if (!Differs("state", loading ? "loading" : $"{noRepository}\n{error.Text("text")}\n{extra}")) return;
        state.Children.Clear();
        if (loading)
        {
            state.Children.Add(new ProgressRing { IsActive = true, Width = 28, Height = 28 });
            return;
        }
        var text = extra == "" ? error.Text("text") : error.Text("text") + "\n" + extra;
        state.Children.Add(Ui.Nothing(Ui.Branch(40), noRepository ? "Nessun repository Git" : "Git non disponibile", text,
            Ui.Button("Riprova", () => Send("git.refresh"))));
    }

    /// Asks whether the project only holds other projects: then the message says to choose one of them.
    async void CheckContainer(string path)
    {
        containerOf = path;
        isContainer = false;
        try
        {
            var info = await window.Store.Info(path);
            if (!Store.Same(containerOf, path)) return;
            isContainer = info.Flag("isContainer");
        }
        catch (EngineException) { return; }
        if (isContainer) DispatcherQueue.TryEnqueue(() => { if (Fields.Text("phase") != "ready") ShowState(Fields); });
    }

    void ShowBar(JsonObject f)
    {
        barInfo.Children.Clear();
        branches.Content = BranchTitle(f);
        if (f["head"] is JsonObject head)
        {
            barInfo.Children.Add(head.Text("kind") == "detached"
                ? Labelled($"Detached HEAD su {Short(head.Text("commit"))}", Ui.Icon(Icons.StatusDot, 12))
                : Labelled(head.Text("name"), Ui.Branch(14), $"Branch corrente: {head.Text("name")}", bold: true));
        }
        if (f["upstream"] is JsonObject upstream)
        {
            var name = upstream.Text("name");
            if (OptionalCount(upstream, "ahead") is { } ahead && OptionalCount(upstream, "behind") is { } behind)
            {
                if (ahead == 0 && behind == 0)
                    barInfo.Children.Add(Labelled("Up to date", null, $"Confronto con {name}, ricontrollato ogni minuto mentre la vista è aperta.", secondary: true));
                var transfer = Child(f, "transfer");
                if (ahead > 0) barInfo.Children.Add(TransferButton("push", $"Push ({ahead})", Icons.Up, $"Esegue git push di {ahead} commit su {name}.", transfer));
                if (behind > 0) barInfo.Children.Add(TransferButton("pull", $"Pull ({behind})", Icons.ToBottom, $"Esegue git pull di {behind} commit da {name} (solo fast-forward).", transfer));
            }
            else barInfo.Children.Add(Labelled("Branch remoto assente", null, $"{name} non esiste più su questo computer.", secondary: true));
        }
        var operation = f.Text("operation");
        if (operation != "") barInfo.Children.Add(OperationButton(operation));
        var action = f.Text("action");
        if (action != "") barInfo.Children.Add(Labelled(action, new ProgressRing { IsActive = true, Width = 12, Height = 12, MinWidth = 12, MinHeight = 12 }));
        var problem = f.Text("problem");
        if (problem != "") barInfo.Children.Add(Labelled("Non aggiornato", Ui.Icon(Icons.Warning, 12), problem, secondary: true));
        var remoteProblem = f.Text("remoteProblem");
        if (remoteProblem != "") barInfo.Children.Add(Labelled("Remote non controllato", Ui.Icon(Icons.Warning, 12), remoteProblem, secondary: true));
        if (f.Flag("isInside") && f["repository"] is JsonObject repository)
            barInfo.Children.Add(Labelled(repository.Text("name"), Ui.Icon(Icons.Folder, 12), $"Il progetto fa parte del repository {repository.Text("root")}", secondary: true));
    }

    /// While a transfer runs neither button can be pressed, and the one pressed says so.
    Button TransferButton(string kind, string title, string glyph, string tip, JsonObject transfer)
    {
        var running = transfer.Text("kind") != "" && transfer.Text("problem") == "";
        var mine = running && transfer.Text("kind") == kind;
        var text = mine ? kind == "push" ? "Push in corso…" : "Pull in corso…" : title;
        FrameworkElement icon = mine ? new ProgressRing { Width = 12, Height = 12, MinWidth = 12, MinHeight = 12 } : Ui.Icon(glyph, 12);
        var button = Ui.Button("", () => Send("git." + kind));
        button.Content = Ui.Row(5, icon, Ui.Text(text, 13));
        button.Padding = new Thickness(8, 3, 8, 3);
        // Nor while another action of the repository runs.
        button.IsEnabled = !running && Fields.Text("action") == "";
        ToolTipService.SetToolTip(button, tip + " Il numero segue l'ultimo fetch.");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, text);
        return button;
    }

    /// The operation in progress: a button that opens the actions that end it.
    Button OperationButton(string operation)
    {
        var icon = Ui.Icon(Icons.Warning, 12);
        icon.Foreground = Ui.Orange();
        var text = Ui.Text($"{operation} in corso", 13);
        text.Foreground = Ui.Orange();
        var button = new Button { Content = Ui.Row(5, icon, text), Padding = new Thickness(8, 3, 8, 3) };
        button.Click += (_, _) => Menu(button, null, new() { ["operation"] = true });
        ToolTipService.SetToolTip(button, "Azioni per l'operazione in corso.");
        return Ui.Subtle(button);
    }

    /// What the button of the branches says: the one branch chosen, how many were chosen, or all or only the current one.
    static string BranchTitle(JsonObject f)
    {
        var filter = f.Texts("branchFilter").ToList();
        if (filter.Count == 1) return f.List("branches").FirstOrDefault(b => b.Text("id") == filter[0])?.Text("name") ?? filter[0];
        if (filter.Count > 1) return $"{filter.Count} branch scelti";
        return f.Flag("allBranches") ? "Tutti i branch" : "Solo branch corrente";
    }

    /// The menu of the branches, filled each time it opens: all or the current one, the remote branches, then each branch to show.
    void FillBranches(MenuFlyout menu)
    {
        var f = Fields;
        var filter = f.Texts("branchFilter").ToList();
        var all = f.Flag("allBranches");
        var remotes = f.Flag("remoteBranches");
        menu.Items.Clear();
        var everything = new ToggleMenuFlyoutItem { Text = "Tutti i branch", IsChecked = filter.Count == 0 && all };
        everything.Click += (_, _) => ShowAll(true);
        menu.Items.Add(everything);
        var current = new ToggleMenuFlyoutItem { Text = "Solo branch corrente", IsChecked = filter.Count == 0 && !all };
        current.Click += (_, _) => ShowAll(false);
        menu.Items.Add(current);
        menu.Items.Add(new MenuFlyoutSeparator());
        // The value is the opposite of what the menu shows, not what the toggle says after the click.
        var remote = new ToggleMenuFlyoutItem { Text = "Mostra branch remoti", IsChecked = remotes };
        remote.Click += (_, _) => Send("git.setRemoteBranches", new() { ["value"] = !remotes });
        menu.Items.Add(remote);
        var names = f.List("branches").ToList();
        if (names.Count == 0) return;
        menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var branch in names)
        {
            var id = branch.Text("id");
            var chosen = filter.Contains(id);
            var item = new ToggleMenuFlyoutItem { Text = branch.Text("name"), IsChecked = chosen };
            // Adds the branch to the ones shown, or removes it.
            item.Click += (_, _) => SetFilter(chosen ? filter.Where(x => x != id).ToList() : filter.Append(id).ToList());
            menu.Items.Add(item);
        }
    }

    /// Every branch, or only the current one: the chosen branches are cleared first.
    void ShowAll(bool all) => window.Dialogs.Run(async () =>
    {
        await window.Store.Engine.Ask("git.setFilter", new() { ["ids"] = new JsonArray() });
        await window.Store.Engine.Ask("git.setAllBranches", new() { ["value"] = all });
    });

    void SetFilter(List<string> ids) => Send("git.setFilter", new() { ["ids"] = new JsonArray(ids.Select(id => (JsonNode?)id).ToArray()) });

    /// Opens a menu from the engine, at a point of `at` or below it.
    void Menu(FrameworkElement at, Windows.Foundation.Point? point, JsonObject target, params MenuFlyoutItemBase[] first) =>
        window.Dialogs.Run(() => actions.ShowMenu(at, point, target, first));

    /// Looks for the search in the graph. An answer that arrives after the text has changed is dropped.
    void Find(bool backwards, bool staying)
    {
        var text = graphSearch.Text;
        if (text == "") return;
        window.Dialogs.Run(async () =>
        {
            var found = await window.Store.Engine.Ask("git.find", new() { ["text"] = text, ["backwards"] = backwards, ["staying"] = staying });
            if (graphSearch.Text != text) return;
            var count = (int)found.Number("count");
            graphFound.Text = count == 0 ? "Nessuno" : $"{(int)found.Number("place")}/{count}";
        });
    }

    /// Typing looks for the text from the selected commit on. Without text there is nothing to look for, and the buttons are hidden.
    void SearchChanged()
    {
        var any = graphSearch.Text != "";
        findPrevious.Visibility = findNext.Visibility = graphFound.Visibility = Shown(any);
        if (any) Find(backwards: false, staying: true);
        else graphFound.Text = "";
    }

    static Visibility Shown(bool show) => show ? Visibility.Visible : Visibility.Collapsed;

    static bool IsDown(VirtualKey key) => InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    /// The menu of the commit row under the pointer, or of the focused one when the keyboard asks.
    void CommitMenu(UIElement sender, ContextRequestedEventArgs e)
    {
        if (ItemOf(e.OriginalSource) is not { Content: GitRow row } item) return;
        e.Handled = true;
        Menu(item, PositionOf(e, item), new() { ["step"] = row.Id });
    }

    /// The menu of the file under the pointer, or of the focused one. Only a file that still exists on disk can be shown.
    void FileMenu(UIElement sender, ContextRequestedEventArgs e)
    {
        if (ItemOf(e.OriginalSource) is not { Content: FileRow file } item) return;
        e.Handled = true;
        var extra = file.FullPath is { } full
            ? new MenuFlyoutItemBase[] { Ui.Item("Mostra in Esplora file", () => Ui.Reveal(full), Icons.Folder) }
            : Array.Empty<MenuFlyoutItemBase>();
        Menu(item, PositionOf(e, item), new() { ["file"] = file.Id }, extra);
    }

    static ListViewItem? ItemOf(object? source)
    {
        for (var node = source as DependencyObject; node != null; node = VisualTreeHelper.GetParent(node))
        {
            if (node is ListViewItem item) return item;
        }
        return null;
    }

    /// Where the pointer was, relative to `element`; none when the keyboard asked.
    static Windows.Foundation.Point? PositionOf(ContextRequestedEventArgs e, UIElement element) => e.TryGetPosition(element, out var point) ? point : null;

    /// Says once why a transfer failed.
    void TellTransferProblem(JsonObject transfer)
    {
        var problem = transfer.Text("problem");
        if (!Differs("transfer", problem) || problem == "") return;
        Send("git.dismissTransfer");
        window.Dialogs.Run(() => window.Dialogs.Tell(transfer.Text("kind") == "pull" ? "Pull non riuscito" : "Push non riuscito", problem));
    }

    void ShowHistory(JsonObject f)
    {
        var history = Child(f, "history");
        var loaded = history.Flag("isLoaded");
        var hasOlder = history.Flag("hasOlder");
        var problem = history.Text("problem");
        var shallow = Child(f, "repository").Flag("isShallow");
        emptyPanel.Visibility = window.Store.Git.Rows.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        if (Differs("empty", !loaded ? "loading" : problem != "" ? "problem\n" + problem : "none")) ShowEmpty(loaded, problem);
        footerText.Text = problem != "" ? problem
            : loaded && !hasOlder && shallow ? "La cronologia si ferma qui: è uno shallow clone."
            : "";
        footerText.Visibility = footerText.Text == "" ? Visibility.Collapsed : Visibility.Visible;
        var count = window.Store.Git.Rows.Count;
        var loading = problem == "" && count > 0 && (!loaded || hasOlder && olderAsked == count);
        footerRing.IsActive = loading;
        footerRing.Visibility = loading ? Visibility.Visible : Visibility.Collapsed;
    }

    /// What the list shows while it has no rows: loading, a problem, or no commit at all.
    void ShowEmpty(bool loaded, string problem)
    {
        emptyPanel.Children.Clear();
        if (!loaded) emptyPanel.Children.Add(new ProgressRing { IsActive = true, Width = 24, Height = 24 });
        else if (problem != "") emptyPanel.Children.Add(Ui.Nothing(Ui.Icon(Icons.Warning, 32), "Cronologia non disponibile", problem));
        else emptyPanel.Children.Add(Ui.Nothing(Ui.Icon(Icons.History, 32), "Nessun commit", "In questo repository non ci sono ancora commit."));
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
        topText.Text = none ? "Scegli un commit del grafo per vederne il contenuto." : failed ? problem : "";
        topText.Visibility = topText.Text == "" ? Visibility.Collapsed : Visibility.Visible;
    }

    /// Fills the header of a commit; the file list is rebuilt with it.
    void ShowCommit(JsonObject c)
    {
        commitId = c.Text("id");
        commitIdText.Text = commitId;
        // Comparing two steps, or the files on disk: the message says which, and the details of one commit are left out.
        var comparedWith = c.Text("comparedWith");
        var comparing = comparedWith != "";
        if (comparing)
        {
            commitMessage.Text = $"Confronto da {Short(comparedWith)} a {(commitId == "" ? "file attuali" : Short(commitId))}";
            commitMerge.Text = "";
        }
        else
        {
            var message = c.Text("message");
            commitMessage.Text = message == "" ? "Senza messaggio" : message;
            var parents = c.Texts("parents").ToList();
            var isStash = window.Store.Git.Rows.Any(r => r.Id == commitId && r.IsStash);
            commitMerge.Text = !isStash && c.Flag("isMerge") && parents.Count > 0
                ? $"Merge commit: il diff è rispetto al primo parent ({Short(parents[0])})."
                : "";
            var date = Local(c.Number("date"));
            commitMeta.Text = $"{c.Text("author")} <{c.Text("email")}>, {date:d MMMM yyyy}, {date:HH:mm}";
        }
        commitMerge.Visibility = Shown(commitMerge.Text != "");
        commitMeta.Visibility = commitIdRow.Visibility = Shown(!comparing);
        endComparison.Visibility = Shown(comparing);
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
        $"{Raw(f, "head")}\n{Raw(f, "upstream")}\n{Raw(f, "transfer")}\n{f.Text("operation")}\n{f.Text("problem")}\n{f.Text("remoteProblem")}\n{Raw(f, "repository")}\n{f.Flag("isInside")}\n" +
        $"{f.Text("action")}\n{Raw(f, "branches")}\n{Raw(f, "branchFilter")}\n{f.Flag("allBranches")}\n{f.Flag("remoteBranches")}";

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
        Reset(item);
        cell.Height = RowHeight;
        cell.Padding = new Thickness(8, 0, 8, 0);
        var isCurrent = !row.IsUncommitted && row.Id == Child(Fields, "head").Text("commit");
        var graph = GraphCanvas(row, isCurrent, row.IsUncommitted || row.IsStash);
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(graph.Width) });
        cell.ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Rest });
        cell.Children.Add(graph);
        if (row.IsUncommitted)
        {
            var count = (int)Fields.Number("fileCount");
            // Faded: it is not a commit.
            cell.Children.Add(Ui.Column(2, Ui.Text("Uncommitted changes", 13, secondary: true),
                Ui.Text(count == 1 ? "1 file modificato" : $"{count} file modificati", 12, secondary: true)).At(0, 1));
            ToolTipService.SetToolTip(cell, null);
            return;
        }
        cell.Children.Add(CommitText(row, isCurrent).At(0, 1));
        ToolTipService.SetToolTip(cell, row.Subject);
    }

    void FillFile(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        cell.Children.Clear();
        cell.ColumnDefinitions.Clear();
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
                FillFileRow(cell, file);
                break;
        }
    }

    static void FillFileRow(Grid cell, FileRow file)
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

        var names = Ui.Column(1, Ui.Text(file.Name, bold: file.NeedsReview));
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
        "submodule" => "Submodule",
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

    /// A piece of the bar: an optional icon, then the text. Secondary text is faded as a whole, icon included.
    static FrameworkElement Labelled(string text, FrameworkElement? icon, string? tip = null, bool bold = false, bool secondary = false, Brush? color = null)
    {
        var row = Ui.Row(5);
        row.Opacity = secondary ? 0.65 : 1;
        if (icon is FontIcon font && color != null) font.Foreground = color;
        if (icon != null) row.Children.Add(icon);
        var label = Ui.Text(text, 13, bold: bold);
        if (color != null) label.Foreground = color;
        row.Children.Add(label);
        if (tip != null) ToolTipService.SetToolTip(row, tip);
        return row;
    }

    /// A reference of a commit: a branch, a remote branch or a tag. The active one is stronger.
    static FrameworkElement Badge(GitReference reference)
    {
        var content = Ui.Row(3);
        if (reference.Kind == "branch") content.Children.Add(Ui.Branch(10));
        else if (reference.Kind == "remoteBranch") content.Children.Add(Ui.Icon(Icons.Cloud, 10));
        else if (reference.Kind == "tag") content.Children.Add(Ui.Icon(Icons.Tag, 10));
        else if (reference.Kind == "stash") content.Children.Add(Ui.Icon(Icons.Package, 10));
        content.Children.Add(Ui.Text(reference.Name, 11, bold: reference.IsCurrent));
        var badge = new Border
        {
            Child = content, Padding = new Thickness(6, 1, 6, 1), CornerRadius = new CornerRadius(9), MaxWidth = 130,
            Background = reference.IsCurrent ? Ui.Tint(60) : Ui.Tint(24),
        };
        var kind = reference.Kind switch
        {
            "remoteBranch" => "Branch remoto: ",
            "tag" => "Tag: ",
            "stash" => "Stash: ",
            _ => reference.IsCurrent ? "Branch corrente: " : "Branch: ",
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
        if (row.References.Count > 2)
        {
            var more = Ui.Text($"+{row.References.Count - 2}", 11, secondary: true);
            ToolTipService.SetToolTip(more, string.Join("\n", row.References.Skip(2).Select(r => r.Name)));
            labels.Children.Add(more);
        }
        top.Children.Add(labels);
        top.Children.Add(Ui.Text(row.Subject == "" ? "Senza messaggio" : row.Subject, 13, bold: isCurrent).At(0, 1));
        var date = Local(row.Date);
        var meta = Ui.Columns(Ui.Rest, Ui.Fit, Ui.Fit);
        meta.Children.Add(Ui.Text(row.Author, 12, secondary: true));
        var when = Ui.Text(date.ToString("d MMM yyyy, HH:mm"), 12, secondary: true);
        when.Margin = new Thickness(6, 0, 0, 0);
        meta.Children.Add(when.At(0, 1));
        var id = Ui.Text(Short(row.Id), 12, secondary: true);
        id.FontFamily = mono;
        id.Margin = new Thickness(6, 0, 0, 0);
        meta.Children.Add(id.At(0, 2));
        return Ui.Column(2, top, meta);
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
            // Not a commit of the branches (the changes, a stash): an empty ring, whose inside hides the lines behind it.
            Ui.Themed(dot, "ApplicationPageBackgroundThemeBrush", brush => dot.Fill = brush);
            dot.Stroke = Lane(row.Color);
        }
        else
        {
            dot.Fill = Lane(row.Color);
            if (isCurrent) Ui.Themed(dot, "TextFillColorPrimaryBrush", brush => dot.Stroke = brush);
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

    static DataTemplate RowTemplate() =>
        (DataTemplate)XamlReader.Load("<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid/></DataTemplate>");
}
