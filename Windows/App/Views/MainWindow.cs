using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using ClaudeCollection.Shell;
using ClaudeCollection.Terminal;
using ClaudeCollection.Updates;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Windows.Storage.Pickers;

namespace ClaudeCollection.Views;

sealed partial class MainWindow : Window
{
    public Store Store { get; } = new();
    public Dialogs Dialogs { get; }
    readonly ProjectHeader header;
    readonly ChatList chats;
    readonly Border headerLine = new() { Height = 1 };
    readonly StackPanel nothing, starting;
    readonly Grid opening = new() { Visibility = Visibility.Collapsed };
    readonly WelcomePage welcome;
    readonly Grid columns = Ui.Columns(new GridLength(280), Ui.Rest).At(1);
    readonly StackPanel tools;
    readonly LimitsCompactButton compactLimits;
    readonly ChatPage chat;
    readonly FilesPage files;
    readonly GitPage git;
    readonly SelectorBar tabs = new() { VerticalAlignment = VerticalAlignment.Center };
    /// The chat tab is the one shown.
    public bool ShowsChats => tabs.SelectedItem == chatTab;
    public event Action? TabChanged;

    readonly SelectorBarItem chatTab = Tab("Chat", Ui.Claude(16, isPlain: true)), filesTab = Tab("File", Ui.Icon(Icons.File, 16)), gitTab = Tab("Git", Ui.Branch(16));

    static SelectorBarItem Tab(string name, FrameworkElement icon)
    {
        // The item leaves no room of its own around a child.
        icon.Margin = new Thickness(10, 6, 10, 6);
        var tab = new SelectorBarItem { Child = icon };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(tab, name);
        return tab;
    }

    readonly Sidebar sidebar;
    readonly Grid content = new();
    readonly InfoBar notice = new() { Severity = InfoBarSeverity.Warning, IsOpen = false, Margin = new Thickness(12), Visibility = Visibility.Collapsed };
    /// The project whose Git state the engine keeps fresh.
    string? gitPath;
    readonly Shortcuts shortcuts;
    readonly Notifications notifications = new();
    readonly TrayIcon tray;
    readonly Updater updater = new();
    /// Chats with a notification still to be seen.
    readonly HashSet<string> notified = [];
    bool isQuitting, isInFront;

    public MainWindow()
    {
        Title = "ClaudeCollection";
        SystemBackdrop = new MicaBackdrop();
        ExtendsContentIntoTitleBar = true;
        Place();
        var icon = Path.Combine(AppContext.BaseDirectory, "ClaudeCollection.ico");
        if (File.Exists(icon)) AppWindow.SetIcon(icon);

        var root = Ui.Rows(new GridLength(48), Ui.Rest);
        Dialogs = new Dialogs(root);
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;

        sidebar = new Sidebar(this);
        header = new ProjectHeader(this) { Padding = new Thickness(32, 12, 32, 16) };
        chats = new ChatList(this) { Margin = new Thickness(32, 20, 32, 0) };
        chat = new ChatPage(this);
        files = new FilesPage(this);
        git = new GitPage(this);
        welcome = new WelcomePage(this);
        nothing = Ui.Nothing(Ui.Icon(Icons.Panel, 40), "Nessun progetto selezionato", "Scegli un progetto dalla barra laterale per vedere le sue chat.");
        starting = Ui.Column(10, new ProgressRing { Width = 40, Height = 40 }, Ui.Text("Caricamento dei progetti…", secondary: true));
        starting.HorizontalAlignment = HorizontalAlignment.Center;
        starting.VerticalAlignment = VerticalAlignment.Center;
        compactLimits = new LimitsCompactButton(this) { VerticalAlignment = VerticalAlignment.Center };

        // Only the middle of the bar moves the window: the rest are buttons.
        var bar = Ui.Columns(Ui.Fit, Ui.Rest, Ui.Fit, new GridLength(146));
        var handle = new Grid { Padding = new Thickness(8, 0, 0, 0), Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        handle.Children.Add(Ui.Text("ClaudeCollection", 12));
        bar.Children.Add(Ui.Row(6, Ui.IconButton(Icons.Panel, "Mostra o nascondi la barra laterale", ToggleSidebar), compactLimits));
        ((FrameworkElement)bar.Children[0]).Margin = new Thickness(8, 0, 0, 0);
        bar.Children.Add(handle.At(0, 1));
        foreach (var tab in new[] { chatTab, filesTab, gitTab }) tabs.Items.Add(tab);
        Ui.Hinted(chatTab, Store.Keys, "Chat", Keys.Chats);
        Ui.Hinted(filesTab, Store.Keys, "File", Keys.Files);
        Ui.Hinted(gitTab, Store.Keys, "Git", Keys.Git);
        tabs.SelectedItem = chatTab;
        tools = Ui.Row(6, tabs, Ui.IconButton(Icons.Refresh, "Aggiorna (F5)", () => Dialogs.Run(Store.Reload))).At(0, 2);
        bar.Children.Add(tools);
        root.Children.Add(bar);
        SetTitleBar(handle);

        var right = Ui.Rows(Ui.Fit, Ui.Fit, Ui.Fit, Ui.Rest).At(0, 1);
        Ui.Themed(right, Ui.Surface, b => right.Background = b);
        right.CornerRadius = new CornerRadius(8, 0, 0, 0);
        Ui.Themed(headerLine, "DividerStrokeColorDefaultBrush", b => headerLine.Background = b);
        right.Children.Add(notice.At(0));
        right.Children.Add(header.At(1));
        right.Children.Add(headerLine.At(2));
        right.Children.Add(content.At(3));
        foreach (var page in new UIElement[] { chats, nothing, starting, files, git, chat }) content.Children.Add(page);
        // Above the content, not in its place: an open chat keeps its state.
        var progress = Ui.Column(10, new ProgressRing { Width = 28, Height = 28 }, Ui.Text("Apertura della chat…", secondary: true));
        progress.HorizontalAlignment = HorizontalAlignment.Center;
        progress.VerticalAlignment = VerticalAlignment.Center;
        opening.Children.Add(progress);
        Ui.Themed(opening, Ui.Surface, b => opening.Background = b);
        Grid.SetRowSpan(opening, 4);
        right.Children.Add(opening);
        columns.Children.Add(sidebar);
        columns.Children.Add(right);
        root.Children.Add(columns);
        root.Children.Add(welcome.At(1));
        root.Children.Add(new UpdateNotice(updater, () => Dialogs.Run(InstallUpdate)).At(1));
        Content = root;

        shortcuts = new Shortcuts(this, root);
        tray = new TrayIcon(icon, "ClaudeCollection") { Items = TrayItems };
        tray.Opened += BringToFront;
        notifications.Opened += id =>
        {
            BringToFront();
            if (Store.OpenChats.Any(c => c.Text("id") == id)) Dialogs.Run(() => Store.ShowOpenChat(id));
        };
        notifications.Start(DispatcherQueue);
        Store.Attention += Notify;

        tabs.SelectionChanged += (_, _) => { ShowSelection(); ShowTools(); TabChanged?.Invoke(); };
        Store.SelectionChanged += () => { ShowSelection(); ShowTools(); };
        Store.OpenChatsChanged += ShowSelection;
        Store.OpeningChanged += ShowOpening;
        Store.ChatShown += () => tabs.SelectedItem = chatTab;
        Store.Engine.Exited += () => gitPath = null; // a new engine does not know it
        Store.Failed += message => { notice.Message = message; notice.IsOpen = true; notice.Visibility = Visibility.Visible; };
        notice.Closed += (_, _) => notice.Visibility = Visibility.Collapsed; // closed, it would still keep its margin
        Activated += (_, e) =>
        {
            isInFront = e.WindowActivationState != WindowActivationState.Deactivated;
            ClearSeen();
            if (root.IsLoaded) Store.SetForeground(isInFront);
        };
        AppWindow.Closing += Closing;
        AppWindow.TitleBar.PreferredTheme = TitleBarTheme.UseDefaultAppMode;
        root.Loaded += (_, _) => { Dialogs.Run(Store.Start); updater.Start(); };
        ShowSidebar();
        ShowSelection();
        ShowTools(); // or the empty files and Git pages would cover each other until the projects are found
    }

    /// Runs what renames or removes a folder, without the File and Git views holding it.
    public async Task<T> Releasing<T>(string folder, Func<Task<T>> work)
    {
        files.Release(folder);
        git.Release(folder);
        try { return await work(); }
        finally
        {
            if (files.Visibility == Visibility.Visible && AppWindow.IsVisible) files.Watch();
            git.Watch();
        }
    }

    void ToggleSidebar()
    {
        Store.Preferences.ShowsSidebar = !Store.Preferences.ShowsSidebar;
        Store.Preferences.Save();
        ShowSidebar();
    }

    /// Without the sidebar its limits move to the title bar.
    void ShowSidebar()
    {
        var isShown = Store.Preferences.ShowsSidebar;
        sidebar.Visibility = isShown ? Visibility.Visible : Visibility.Collapsed;
        columns.ColumnDefinitions[0].Width = isShown ? new GridLength(280) : new GridLength(0);
        compactLimits.IsWanted = !isShown && Store.Roots.Any();
    }

    void ShowOpening()
    {
        var isOpening = Store.Opening != null && Store.Same(Store.Opening, Store.Selected);
        opening.Visibility = isOpening ? Visibility.Visible : Visibility.Collapsed;
        ((ProgressRing)((StackPanel)opening.Children[0]).Children[0]).IsActive = isOpening;
    }

    /// In the middle of the screen, and never larger than it. Windows wants real pixels here.
    void Place()
    {
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        var scale = GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this)) / 96.0;
        int width = Math.Min((int)(1280 * scale), area.Width), height = Math.Min((int)(860 * scale), area.Height);
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = Math.Min((int)(760 * scale), area.Width);
            presenter.PreferredMinimumHeight = Math.Min((int)(480 * scale), area.Height);
        }
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - width) / 2, area.Y + (area.Height - height) / 2, width, height));
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern uint GetDpiForWindow(nint window);
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SetForegroundWindow(nint window);

    /// A key pressed in the page of the messages.
    public void PressKey(int code, bool isControl, bool isShift) => shortcuts.Press(code, isControl, isShift);

    public void FocusSearch()
    {
        if (!Store.Preferences.ShowsSidebar) ToggleSidebar();
        sidebar.FocusSearch();
    }

    void ShowSelection()
    {
        if (isQuitting) return; // the last events of the engine can arrive after the window has gone
        var isChat = Store.Selected == null || tabs.SelectedItem == chatTab;
        static Visibility When(bool isShown) => isShown ? Visibility.Visible : Visibility.Collapsed;
        var hasRoots = Store.Roots.Any();
        welcome.Visibility = When(!hasRoots);
        columns.Visibility = When(hasRoots);
        tools.Visibility = When(hasRoots && Store.Selected != null);
        ShowSidebar();
        ShowOpening();
        Store.SetChatOnScreen(isChat && AppWindow.IsVisible);
        ClearSeen();
        var open = isChat ? Store.VisibleChat : null;
        // Before its content: a hidden control cannot take the focus.
        chat.Visibility = open == null ? Visibility.Collapsed : Visibility.Visible;
        if (isChat) chat.Show(open);
        // The project stays above its three views; an open chat takes the whole space.
        header.Visibility = headerLine.Visibility = When(Store.Selected != null && open == null);
        if (open == null) header.Show(Store.Selected);
        chats.Visibility = When(isChat && open == null && Store.Selected != null);
        if (isChat && open == null) chats.Show(Store.Selected);
        var isStarting = hasRoots && Store.IsStarting && Store.Selected == null;
        starting.Visibility = When(isStarting);
        ((ProgressRing)starting.Children[0]).IsActive = isStarting;
        nothing.Visibility = When(Store.Selected == null && !isStarting);
    }

    public Task Go(int tab)
    {
        tabs.SelectedItem = tabs.Items[tab];
        return Task.CompletedTask;
    }

    void ShowTools()
    {
        if (isQuitting) return;
        var path = Store.Selected;
        bool isFiles = path != null && tabs.SelectedItem == filesTab, isGit = path != null && tabs.SelectedItem == gitTab;
        files.Visibility = isFiles ? Visibility.Visible : Visibility.Collapsed;
        git.Visibility = isGit ? Visibility.Visible : Visibility.Collapsed;
        if (isFiles && AppWindow.IsVisible) files.Show(path); else files.Unwatch();
        if (!isGit) git.Unwatch();
        var wanted = isGit ? path : null;
        // The same project again: the engine has already refreshed it, and a new start would lose the position in the list.
        if (Store.Same(wanted, gitPath)) return;
        var previous = gitPath;
        gitPath = wanted;
        Dialogs.Run(async () =>
        {
            try
            {
                if (wanted == null) { await Store.Engine.Ask("git.hide", new() { ["path"] = previous }); return; }
                await Store.ShowGit(wanted);
            }
            catch (EngineException e)
            {
                // Otherwise the view would believe it is up to date until another project is chosen.
                if (wanted != null && Store.Same(wanted, gitPath)) gitPath = null;
                if (e.Code != "engineEnded") throw; // the notice at the top already says it
                return;
            }
            if (Store.Same(wanted, gitPath)) git.Show();
        });
    }

    public void BringToFront()
    {
        if (isQuitting) return;
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } presenter) presenter.Restore();
        AppWindow.Show();
        Activate();
        SetForegroundWindow(WinRT.Interop.WindowNative.GetWindowHandle(this));
        ShowSelection();
        FollowGit(true);
    }

    /// Near the clock nobody looks at the Git view: neither the disk nor the remote is followed.
    async void FollowGit(bool value)
    {
        if (value) git.Watch(); else git.Unwatch();
        try { await Store.Engine.Ask("git.follow", new() { ["value"] = value }); }
        catch (EngineException e) { Log.Write(e); }
    }

    void Closing(AppWindow sender, AppWindowClosingEventArgs e)
    {
        if (isQuitting) return;
        e.Cancel = true;
        if (!Store.Preferences.StaysInTray) { Quit(); return; }
        // The chats go on; the icon near the clock brings the window back.
        AppWindow.Hide();
        isInFront = false;
        files.Unwatch();
        FollowGit(false);
        Store.SetChatOnScreen(false);
        Store.SetForeground(false);
        if (Store.Preferences.KnowsTray) return;
        Store.Preferences.KnowsTray = true;
        Store.Preferences.Save();
        notifications.Tell("ClaudeCollection resta attiva", "La trovi vicino all'orologio. Per chiuderla del tutto, fai clic destro sull'icona e scegli Esci.");
    }

    /// The chat on screen needs no notification.
    bool IsSeen(string chat) => isInFront && ShowsChats && Store.VisibleChat?.Id == chat;

    void ClearSeen()
    {
        if (Store.VisibleChat is { } shown && IsSeen(shown.Id) && notified.Remove(shown.Id)) notifications.Clear(shown.Id);
    }

    void Notify(System.Text.Json.Nodes.JsonObject p)
    {
        if (!Store.Preferences.Notifications || IsSeen(p.Text("chat"))) return;
        notified.Add(p.Text("chat"));
        notifications.Show(p.Text("chat"), p.Text("project"), p.Text("title"), p.Text("kind"));
    }

    async Task<IReadOnlyList<TrayItem>> TrayItems()
    {
        void Open(Func<Task> action) { BringToFront(); Dialogs.Run(action); }
        var items = new List<TrayItem> { new("Progetti recenti", IsEnabled: false) };
        IEnumerable<System.Text.Json.Nodes.JsonObject> recent = [];
        // Without the engine the rest of the menu must work all the same, above all Esci.
        try { recent = (await Store.Engine.Ask("projects.recent")).List("projects"); }
        catch (EngineException e) { Log.Write(e.Code); }
        foreach (var p in recent)
        {
            var path = p.Text("path");
            var chats = p.List("chats").ToList();
            var menu = new List<TrayItem>
            {
                new("Nuova chat", () => Open(() => Launch(path))),
                new("Continua ultima chat", () => Open(() => ContinueLast(path)), IsEnabled: chats.Count > 0),
            };
            if (chats.Count > 0) menu.Add(TrayItem.Separator);
            foreach (var saved in chats)
            {
                var (id, title) = (saved.Text("id"), saved.Text("title"));
                menu.Add(new(title != "" ? title : $"Chat del {DateTimeOffset.FromUnixTimeMilliseconds((long)saved.Number("date")).LocalDateTime:d MMM yyyy, HH:mm}", () => Open(() => Launch(path, id, title != "" ? title : null))));
            }
            items.Add(new(p.Text("name"), Children: menu));
        }
        items.AddRange([TrayItem.Separator, new("Apri ClaudeCollection", BringToFront), new("Aggiorna", () => Dialogs.Run(Store.Reload)), TrayItem.Separator, new("Esci", Quit)]);
        return items;
    }

    public async void Quit() => await TryQuit();

    Task InstallUpdate() => updater.Install(TryQuit);

    /// False if the user prefers to leave the chats at work. `last` runs when the app is certain to end: if it fails, the app stays open.
    async Task<bool> TryQuit(Action? last = null)
    {
        if (isQuitting) return true;
        Dialogs.Dismiss(); // the question below would wait behind it
        var busy = Store.BusyChats;
        if (busy > 0) BringToFront();
        if (busy > 0 && !await Dialogs.Confirm(busy == 1 ? "Una chat è ancora al lavoro" : $"{busy} chat sono ancora al lavoro",
            "Uscendo, il lavoro in corso verrà interrotto. Le conversazioni restano salvate.", "Interrompi ed esci")) return false;
        last?.Invoke();
        isQuitting = true;
        updater.Stop();
        App.Closing();
        files.Unwatch();
        git.Unwatch();
        AppWindow.Hide();
        tray.Dispose();
        await notifications.Stop();
        await chat.CloseTerminals();
        await Store.Engine.Close();
        // In this order: leaving with a web page still open counts as a crash for Windows. The app ends with its only window.
        chat.CloseWebPages();
        Close();
        return true;
    }

    // Actions shared by the views

    bool isLaunching;

    /// Every way to start or resume a chat ends here.
    public async Task Launch(string path, string? session = null, string? title = null)
    {
        if (Store.Preferences.Terminal == "")
        {
            if (await Dialogs.AskDestination() is not { } choice) return;
            Store.Preferences.Terminal = choice;
            Store.Preferences.Save();
        }
        if (Store.Preferences.Terminal == "terminal") { await LaunchInTerminal(path, session); return; }
        // A double click, or a key held down, must not open two chats.
        if (isLaunching) return;
        isLaunching = true;
        try { await LaunchInApp(path, session, title); }
        finally { isLaunching = false; }
    }

    async Task LaunchInApp(string path, string? session, string? title)
    {
        var acceptsOutdated = false;
        while (true)
        {
            try
            {
                await Store.OpenChat(path, session, title, acceptsOutdated);
                return;
            }
            catch (EngineException e) when (e.Code == "untrusted")
            {
                if (!await Dialogs.Confirm("Ti fidi di questa cartella?", $"{path}\n\n{e.Message}", "Mi fido")) return;
                await Store.Engine.Ask("folder.trust", new() { ["path"] = path });
            }
            catch (EngineException e) when (e.Code == "claudeOutdated" && !acceptsOutdated)
            {
                if (!await Dialogs.Confirm("Claude Code va aggiornato", e.Message, "Continua lo stesso")) return;
                acceptsOutdated = true;
            }
            catch (EngineException e) when (e.Code is "claudeMissing" or "folderMissing" or "invalidOptions")
            {
                await Explain(e, path);
                return;
            }
        }
    }

    async Task Explain(EngineException e, string path)
    {
        switch (e.Code)
        {
            case "claudeMissing":
                await Dialogs.Tell("Claude Code non è installato", "Installalo da claude.com/claude-code e controlla che il comando “claude” funzioni nel terminale, poi riprova.");
                break;
            case "folderMissing":
                await Dialogs.Tell("La cartella del progetto non è disponibile", $"{path}\n\nPotrebbe essere stata spostata, rinominata o eliminata. Aggiorna l'elenco dei progetti.");
                break;
            default:
                if (await Dialogs.TellOrSettings("Controlla le opzioni extra", e.Message)) await ShowSettings("claude");
                break;
        }
    }

    /// What an agent or a command in the background is doing.
    public Task ShowBackground(string chat, string item, bool isAgent) => isAgent ? new AgentDetail(this, chat, item).Show() 
        : new ShellDetail(this, chat, item, Store.Chats.GetValueOrDefault(chat)?.Fields.List("tasks").FirstOrDefault(t => t.Text("id") == item)?.Text("title") ?? "").Show();

    /// `pick`: Claude Code shows its own list of chats.
    public async Task LaunchInTerminal(string path, string? session = null, bool pick = false)
    {
        try { ExternalTerminal.Open(await Store.Engine.Ask("terminal.command", new() { ["path"] = path, ["session"] = session, ["pick"] = pick })); }
        catch (EngineException e) when (e.Code is "claudeMissing" or "folderMissing" or "invalidOptions") { await Explain(e, path); }
    }

    public async Task ContinueLast(string path)
    {
        var chats = await Store.Engine.Ask("chats.list", new() { ["path"] = path });
        if (chats.List("chats").FirstOrDefault() is { } last) await Launch(path, last.Text("id"), last.Text("title"));
    }

    public async Task AddRoot()
    {
        var result = await new FolderPicker(AppWindow.Id).PickSingleFolderAsync();
        if (result?.Path is { Length: > 0 } path) await Store.AddRoot(path);
    }

    public Task NewProject() => Store.Roots.Any() ? new NewProjectDialog(this).Show() : AddRoot();

    public Task ShowSettings() => ShowSettings(Store.Preferences.SettingsPage);

    /// `page`: one of those in SettingsDialog.
    public async Task ShowSettings(string page)
    {
        Store.Preferences.SettingsPage = page;
        if (await new SettingsDialog(this, updater, notifications).Show()) await InstallUpdate();
        ShowSelection(); // the roots may have changed
    }
}
