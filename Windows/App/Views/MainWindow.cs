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
using Windows.System;

namespace ClaudeCollection.Views;

sealed partial class MainWindow : Window
{
    public Store Store { get; } = new();
    public Dialogs Dialogs { get; }
    readonly ProjectPage project;
    readonly ChatPage chat;
    readonly FilesPage files;
    readonly GitPage git;
    readonly SelectorBar tabs = new() { Padding = new Thickness(12, 0, 12, 0) };
    /// The chat tab is the one shown.
    public bool ShowsChats => tabs.SelectedItem == chatTab;
    public event Action? TabChanged;

    readonly SelectorBarItem chatTab = new() { Text = "Chat" }, filesTab = new() { Text = "File" }, gitTab = new() { Text = "Git" };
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

        var root = Ui.Rows(new GridLength(40), Ui.Rest);
        Dialogs = new Dialogs(root);
        var bar = new Grid { Padding = new Thickness(16, 0, 0, 0) }.At(0);
        bar.Children.Add(Ui.Text("ClaudeCollection", 12));
        root.Children.Add(bar);
        SetTitleBar(bar);

        sidebar = new Sidebar(this);
        project = new ProjectPage(this);
        chat = new ChatPage(this);
        files = new FilesPage(this);
        git = new GitPage(this);
        foreach (var tab in new[] { chatTab, filesTab, gitTab }) tabs.Items.Add(tab);
        tabs.SelectedItem = chatTab;
        var right = Ui.Rows(Ui.Fit, Ui.Fit, Ui.Fit, Ui.Rest).At(0, 1);
        right.Background = Ui.Tint(12);
        right.Children.Add(notice.At(0));
        right.Children.Add(new UpdateNotice(updater, () => Dialogs.Run(InstallUpdate)).At(1));
        right.Children.Add(tabs.At(2));
        right.Children.Add(content.At(3));
        foreach (var page in new UIElement[] { project, files, git, chat }) content.Children.Add(page);
        var columns = Ui.Columns(new GridLength(300), Ui.Rest).At(1);
        columns.Children.Add(sidebar);
        columns.Children.Add(right);
        root.Children.Add(columns);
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
        ShowSelection();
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

    public void FocusSearch() => sidebar.FocusSearch();

    void ShowSelection()
    {
        if (isQuitting) return; // the last events of the engine can arrive after the window has gone
        var isChat = Store.Selected == null || tabs.SelectedItem == chatTab;
        tabs.Visibility = Store.Selected == null ? Visibility.Collapsed : Visibility.Visible;
        Store.SetChatOnScreen(isChat && AppWindow.IsVisible);
        ClearSeen();
        var open = isChat ? Store.VisibleChat : null;
        // Before its content: a hidden control cannot take the focus.
        chat.Visibility = open == null ? Visibility.Collapsed : Visibility.Visible;
        if (isChat) chat.Show(open);
        project.Visibility = isChat && open == null ? Visibility.Visible : Visibility.Collapsed;
        if (isChat && open == null) project.Show(Store.Selected);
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
        if (isFiles) files.Show(path);
        var wanted = isGit ? path : null;
        // The same project again: the engine has already refreshed it, and a new start would lose the position in the list.
        if (Store.Same(wanted, gitPath)) return;
        var previous = gitPath;
        gitPath = wanted;
        Dialogs.Run(async () =>
        {
            if (wanted == null) { await Store.Engine.Ask("git.hide", new() { ["path"] = previous }); return; }
            await Store.ShowGit(wanted);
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
    }

    void Closing(AppWindow sender, AppWindowClosingEventArgs e)
    {
        if (isQuitting) return;
        e.Cancel = true;
        if (!Store.Preferences.StaysInTray) { Quit(); return; }
        // The chats go on; the icon near the clock brings the window back.
        AppWindow.Hide();
        isInFront = false;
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
        foreach (var p in (await Store.Engine.Ask("projects.recent")).List("projects"))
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
                menu.Add(new(title != "" ? title : $"Chat del {Ui.Date(saved.Number("date"))}", () => Open(() => Launch(path, id, title != "" ? title : null))));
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
                await Dialogs.Tell(e.Code switch
                {
                    "claudeMissing" => "Claude Code non è installato",
                    "folderMissing" => "La cartella del progetto non è disponibile",
                    _ => "Controlla le opzioni extra",
                }, e.Message);
                return;
            }
        }
    }

    /// What an agent or a command in the background is doing.
    public Task ShowBackground(string chat, string item, bool isAgent) => isAgent ? new AgentDetail(this, chat, item).Show() : new ShellDetail(this, chat, item).Show();

    public async Task LaunchInTerminal(string path, string? session = null) =>
        ExternalTerminal.Open(await Store.Engine.Ask("terminal.command", new() { ["path"] = path, ["session"] = session }));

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

    public async Task NewProject()
    {
        var roots = Store.Roots.ToList();
        if (roots.Count == 0) { await AddRoot(); return; }
        var name = new TextBox { Header = "Nome", PlaceholderText = "nome-del-progetto" };
        var where = new ComboBox { Header = "Cartella", ItemsSource = roots, SelectedIndex = 0, HorizontalAlignment = HorizontalAlignment.Stretch };
        var dialog = new ContentDialog
        {
            Title = "Nuovo progetto", PrimaryButtonText = "Crea", CloseButtonText = "Annulla", DefaultButton = ContentDialogButton.Primary, IsPrimaryButtonEnabled = false,
            Content = Ui.Column(12, Ui.Text("Verrà creata una cartella con un CLAUDE.md.", wrap: true), name, where),
        };
        name.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = name.Text.Trim() != "";
        if (await Dialogs.Show(dialog) != ContentDialogResult.Primary) return;
        var made = await Store.Engine.Ask("projects.create", new() { ["name"] = name.Text.Trim(), ["root"] = roots[where.SelectedIndex] });
        await Store.Reload();
        Store.Select(made.Text("path"));
        await Launch(made.Text("path"));
    }

    public async Task ShowSettings()
    {
        var p = Store.Preferences;
        var roots = new StackPanel { Spacing = 4 };
        void ListRoots()
        {
            roots.Children.Clear();
            foreach (var path in Store.Roots.ToList())
            {
                var row = Ui.Columns(Ui.Rest, Ui.Fit);
                row.Children.Add(Ui.Text(path));
                row.Children.Add(Ui.Button("Rimuovi", () => Dialogs.Run(async () => { await Store.RemoveRoot(path); ListRoots(); })).At(0, 1));
                roots.Children.Add(row);
            }
        }
        ListRoots();
        var destination = new ComboBox { Header = "Apri le chat in", ItemsSource = new List<string> { "Questa app", "Terminale" }, SelectedIndex = p.Terminal switch { "app" => 0, "terminal" => 1, _ => -1 }, PlaceholderText = "Chiedi alla prima chat" };
        var flags = new TextBox { Header = "Opzioni extra", PlaceholderText = "es. --model opus", Text = p.ExtraFlags };
        var flat = new ToggleSwitch { Header = "Mostra i progetti in un elenco unico", OnContent = "Sì", OffContent = "No", IsOn = p.Flat };
        var notify = new ToggleSwitch { Header = "Notifiche quando una chat finisce o ti aspetta", OnContent = "Sì", OffContent = "No", IsOn = p.Notifications };
        var blocked = Ui.Text("Windows non mostra le notifiche di questa app: controlla Impostazioni di Windows > Sistema > Notifiche.", 12, secondary: true, wrap: true);
        blocked.Visibility = notifications.IsBlocked ? Visibility.Visible : Visibility.Collapsed;
        var stays = new ToggleSwitch { Header = "Chiudendo la finestra, resta attiva vicino all'orologio", OnContent = "Sì", OffContent = "No", IsOn = p.StaysInTray };
        var claude = Ui.Text("Claude Code: ricerca in corso…", 12, secondary: true, wrap: true);
        Dialogs.Run(async () =>
        {
            var status = await Store.Engine.Ask("claude.status");
            claude.Text = status.Flag("installed") ? $"Claude Code {status.Text("version")}: {status.Text("path")}" : "Claude Code non trovato";
        });
        var installs = false;
        // Here and not in a dialog: Windows shows one at a time.
        var outcome = Ui.Text("", 12, secondary: true, wrap: true);
        outcome.Visibility = Visibility.Collapsed;
        var install = Ui.Button("Aggiorna e riavvia", () => { installs = true; Dialogs.Dismiss(); }, accent: true);
        install.Visibility = Visibility.Collapsed;
        Button check = null!;
        check = Ui.Button(updater.CanInstall ? "Cerca aggiornamenti" : "Scarica l'ultima versione", () => Dialogs.Run(async () =>
        {
            if (!updater.CanInstall) { await Launcher.LaunchUriAsync(new Uri(Updater.Page)); return; }
            check.IsEnabled = false;
            outcome.Visibility = Visibility.Visible;
            outcome.Text = "Ricerca in corso…";
            try
            {
                var newer = await updater.CheckNow();
                outcome.Text = newer == null ? $"La versione {updater.InstalledVersion} è la più recente."
                    : $"Versione {newer} disponibile. L'app si chiuderà e si riaprirà aggiornata.";
                install.Visibility = newer != null && updater.State != Updater.Stage.Installing ? Visibility.Visible : Visibility.Collapsed;
            }
            catch (Exception e) { outcome.Text = "Impossibile cercare aggiornamenti. " + Updater.Explain(e); }
            check.IsEnabled = true;
        }));
        var panel = Ui.Column(16,
            Ui.Column(8, Ui.Text("Cartelle dei progetti", bold: true), roots, Ui.Button("Aggiungi cartella…", () => Dialogs.Run(async () => { await AddRoot(); ListRoots(); }))),
            flat, Ui.Column(4, notify, blocked), stays, destination, flags, new ActiveHours(this), claude,
            Ui.Column(8, Ui.Text($"ClaudeCollection {updater.InstalledVersion}", 12, secondary: true), outcome, Ui.Row(8, check, install)));
        await Dialogs.Show(new ContentDialog { Title = "Impostazioni", CloseButtonText = "Fine", Content = new ScrollViewer { Content = panel, Padding = new Thickness(0, 0, 16, 0) } });
        if (destination.SelectedIndex >= 0) p.Terminal = destination.SelectedIndex == 1 ? "terminal" : "app";
        p.Flat = flat.IsOn;
        p.Notifications = notify.IsOn;
        p.StaysInTray = stays.IsOn;
        await Store.Changed();
        if (flags.Text.Trim() != p.ExtraFlags) await Store.SetExtraFlags(flags.Text.Trim());
        if (installs) await InstallUpdate();
    }
}
