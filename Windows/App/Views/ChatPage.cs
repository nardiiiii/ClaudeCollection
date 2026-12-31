using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;

namespace ClaudeCollection.Views;

/// One chat: messages, what Claude asks, and where to write.
sealed partial class ChatPage : Grid
{
    readonly MainWindow window;
    readonly Store store;
    readonly TextBlock title = Ui.Text("", 15, bold: true), project = Ui.Text("", 12, secondary: true), status = Ui.Text("", 12);
    readonly ContentControl mark = new() { VerticalAlignment = VerticalAlignment.Center };
    readonly StackPanel tasks = Ui.Row(6), requests = Ui.Column(10);
    readonly ScrollViewer taskRow, requestArea;
    readonly Grid taskArea = new() { MaxWidth = 1200, Margin = new Thickness(16, 0, 16, 8), VerticalAlignment = VerticalAlignment.Bottom };
    readonly Dictionary<string, RequestPanel> shownRequests = [];
    readonly ConversationView conversation;
    readonly Composer composer;
    readonly TerminalView terminal;
    readonly StackPanel bottom, switching;
    readonly Button surface, close, listButton;
    readonly Grid main = Ui.Rows(Ui.Fit, Ui.Rest, Ui.Fit), dropTarget = new() { Visibility = Visibility.Collapsed };
    readonly Border side;
    readonly ChatList sideList;
    bool isListOpen;
    ChatState? chat;

    public ChatPage(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Rest });
        ColumnDefinitions.Add(new ColumnDefinition { Width = Ui.Fit });

        var header = Ui.Columns(Ui.Rest, Ui.Fit);
        header.Padding = new Thickness(16, 8, 12, 8);
        header.ColumnSpacing = 8;
        Ui.Themed(header, "DividerStrokeColorDefaultBrush", b => header.BorderBrush = b);
        header.BorderThickness = new Thickness(0, 0, 0, 1);
        project.MaxWidth = 320;
        var heading = Ui.Column(1, title, Ui.Row(5, mark, project, status));
        // Without a background the empty parts would not receive the pointer.
        heading.Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent);
        heading.DoubleTapped += (_, _) => Run(Rename);
        var headingMenu = new MenuFlyout();
        headingMenu.Items.Add(Ui.Item("Rinomina chat…", () => Run(Rename), Icons.Rename));
        heading.ContextFlyout = headingMenu;
        header.Children.Add(heading);
        listButton = Ui.IconButton(Icons.List, "Elenco chat", ToggleList);
        surface = Ui.IconButton(Icons.Terminal, ToTerminal, () => Run(SwitchSurface));
        close = Ui.IconButton(Icons.Close, "Chiudi la chat", () => Run(Close), 12);
        var create = Ui.IconButton(Icons.Add, "Nuova chat", () => Run(c => window.Launch(c.Path)));
        Ui.Hinted(create, store.Keys, "Nuova chat", Keys.NewChat);
        var rename = Ui.IconButton(Icons.Rename, "Rinomina chat", () => Run(Rename));
        header.Children.Add(Ui.Row(2, create, listButton, rename, surface, close).At(0, 1));
        main.Children.Add(header);

        conversation = new ConversationView(window);
        terminal = new TerminalView(window);
        composer = new Composer(window, () => chat is { } shown ? SwitchSurface(shown) : Task.CompletedTask);
        composer.Sent += conversation.GoToBottom;
        taskRow = new ScrollViewer { Content = tasks, HorizontalScrollMode = ScrollMode.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, HorizontalAlignment = HorizontalAlignment.Left };
        // Over the messages and beside Clawd, who is drawn by their page: he must stand on what is below, not on this row.
        taskArea.Children.Add(taskRow);
        Canvas.SetZIndex(taskArea, 1);
        main.Children.Add(taskArea.At(1));
        conversation.ClawdResized += width => taskRow.Margin = new Thickness(0, 0, width, 0);
        conversation.Covered += isCovered => taskRow.Visibility = isCovered ? Visibility.Collapsed : Visibility.Visible;
        // Several requests can wait together: all of them are here, and the messages stay visible above.
        requestArea = new ScrollViewer { Content = requests, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        SizeChanged += (_, e) => requestArea.MaxHeight = Math.Max(180, e.NewSize.Height * 0.6);
        bottom = Ui.Column(8, requestArea, composer);
        bottom.MaxWidth = 1200;
        bottom.Margin = new Thickness(16, 0, 16, 14);
        // The "/" list is drawn over the messages.
        Canvas.SetZIndex(bottom, 1);
        main.Children.Add(bottom.At(2));
        switching = Ui.Column(10, new ProgressRing { Width = 28, Height = 28 }, Ui.Text("Cambio vista…", secondary: true));
        switching.HorizontalAlignment = HorizontalAlignment.Center;
        switching.VerticalAlignment = VerticalAlignment.Center;
        main.Children.Add(switching.At(1));
        // Last: programs that read the window, such as Narrator, may stop at a web page.
        main.Children.Add(conversation.At(1));
        SetRowSpan(terminal, 2);
        main.Children.Add(terminal.At(1));
        Children.Add(main);

        sideList = new ChatList(window, true);
        sideList.Margin = new Thickness(12);
        side = new Border { Width = 260, BorderThickness = new Thickness(1, 0, 0, 0), Child = sideList, Visibility = Visibility.Collapsed };
        Ui.Themed(side, "DividerStrokeColorDefaultBrush", b => side.BorderBrush = b);
        Children.Add(side.At(0, 1));
        SizeChanged += (_, e) => side.Width = Math.Min(260, Math.Max(180, e.NewSize.Width * 0.36));

        AcceptDrops();
        store.ChatEvent += (from, _, _) => { if (from.Id == chat?.Id) Update(); };
    }

    const string ToTerminal = "Passa al terminale incorporato", ToChat = "Torna alla chat";

    static bool IsInTerminal(ChatState chat) => chat.Fields.Text("surface") == "terminal";

    /// Files can be left anywhere on the chat. The cover is what receives them: the page of the messages would keep them for itself.
    void AcceptDrops()
    {
        var frame = new Border { BorderThickness = new Thickness(2), CornerRadius = new CornerRadius(12), Margin = new Thickness(6), Background = Ui.Tint(16) };
        Ui.Themed(frame, "AccentFillColorDefaultBrush", b => frame.BorderBrush = b);
        dropTarget.Children.Add(frame);
        SetRowSpan(dropTarget, 3);
        Canvas.SetZIndex(dropTarget, 2);
        main.Children.Add(dropTarget);
        main.AllowDrop = dropTarget.AllowDrop = true;
        void Over(object sender, DragEventArgs e)
        {
            if (!e.DataView.Contains(StandardDataFormats.StorageItems) || chat is not { } shown || IsInTerminal(shown)) return;
            e.AcceptedOperation = DataPackageOperation.Link;
            e.Handled = true;
            dropTarget.Visibility = Visibility.Visible;
        }
        main.DragEnter += Over;
        main.DragOver += Over;
        dropTarget.DragLeave += (_, _) => dropTarget.Visibility = Visibility.Collapsed;
        conversation.FilesOver += () => { if (chat is { } shown && !IsInTerminal(shown)) dropTarget.Visibility = Visibility.Visible; };
        // A drag that ends outside leaves no other sign.
        dropTarget.PointerMoved += (_, _) => dropTarget.Visibility = Visibility.Collapsed;
        main.Drop += (_, e) =>
        {
            dropTarget.Visibility = Visibility.Collapsed;
            if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            e.Handled = true;
            var deferral = e.GetDeferral();
            window.Dialogs.Run(async () =>
            {
                try { composer.Attach((await e.DataView.GetStorageItemsAsync()).Select(i => i.Path)); }
                finally { deferral.Complete(); }
            });
        };
    }

    /// The same conversation goes on in Claude Code's own interface, or comes back.
    async Task SwitchSurface(ChatState shown)
    {
        var isBusy = shown.Fields.Flag("isBusy");
        if (isBusy && !await window.Dialogs.Confirm("Cambiare vista?",
            "Claude sta lavorando, aspetta una tua risposta o ha comandi aperti in background. Tutto ciò che è in corso verrà interrotto; la conversazione resta salvata.", "Interrompi e cambia vista")) return;
        await store.Ask(shown.Id, IsInTerminal(shown) ? "chat.closeTerminal" : "chat.openTerminal", new() { ["confirmed"] = isBusy });
    }

    void Run(Func<ChatState, Task> action)
    {
        if (chat is { } shown) window.Dialogs.Run(() => action(shown));
    }

    Task Rename(ChatState shown) => ChatRename.Ask(window, shown.Path, shown.Id, shown.Title);

    public void Show(ChatState? shown)
    {
        if (chat == shown) return;
        chat = shown;
        composer.Show(shown);
        conversation.Show(shown);
        Update();
        ShowSide();
        if (shown != null && !IsInTerminal(shown)) composer.FocusText();
    }

    public Task CloseTerminals() => terminal.CloseAll();

    public void CloseWebPages()
    {
        terminal.CloseWebPage();
        conversation.CloseWebPage();
    }

    // The other chats of the project

    void ToggleList()
    {
        if (chat is not { } shown) return;
        if (store.Preferences.ChatList == "sidebar") { isListOpen = !isListOpen; ShowSide(); return; }
        isListOpen = false;
        ShowSide();
        var flyout = new Flyout { ShouldConstrainToRootBounds = false };
        var list = new ChatList(window, true, () => flyout.Hide()) { Width = 336, Height = 400 };
        list.Show(shown.Path);
        flyout.Content = list;
        flyout.ShowAt(listButton);
    }

    void ShowSide()
    {
        var isOpen = isListOpen && store.Preferences.ChatList == "sidebar" && chat != null;
        side.Visibility = isOpen ? Visibility.Visible : Visibility.Collapsed;
        if (isOpen) sideList.Show(chat!.Path);
    }

    /// While Claude is busy the user chooses; clicking elsewhere or Esc leaves everything as it is.
    async Task Close(ChatState shown)
    {
        if (!shown.Fields.Flag("isBusy"))
        {
            try { await store.CloseChat(shown, false); return; }
            catch (EngineException e) when (e.Code == "busy") { } // it has just started to work
        }
        var isWaiting = shown.Fields.Text("state") == "waiting";
        var flyout = new Flyout();
        Button Choice(string text, Func<Task> action, bool accent = false)
        {
            var button = Ui.Button(text, () => { flyout.Hide(); window.Dialogs.Run(action); }, accent);
            button.HorizontalAlignment = HorizontalAlignment.Stretch;
            return button;
        }
        var stop = Choice("Interrompi e chiudi", () => store.CloseChat(shown, true));
        stop.Foreground = Ui.Red();
        var panel = Ui.Column(12,
            Ui.Column(2, Ui.Text(isWaiting ? "Claude aspetta una tua risposta" : "La chat è ancora al lavoro", 15, bold: true, wrap: true),
                Ui.Text("Se non lo interrompi, ritrovi la chat tra quelle aperte nella barra laterale.", 13, secondary: true, wrap: true)),
            Ui.Column(6, Choice(isWaiting ? "Chiudi e rispondi dopo" : "Chiudi e lascia lavorare", () => store.Leave(shown), accent: true), stop));
        panel.Width = 250;
        flyout.Content = panel;
        flyout.ShowAt(close);
    }

    // What the engine says

    string shownMark = "";
    void Update()
    {
        if (chat is not { } shown) { ShowRequests("", []); terminal.Show(null); return; }
        var f = shown.Fields;
        var state = f.Text("state");
        bool isInTerminal = IsInTerminal(shown), isSwitching = state == "switching";
        var hasReturned = !isInTerminal && !isSwitching && (terminal.Visibility == Visibility.Visible || switching.Visibility == Visibility.Visible);
        terminal.Visibility = isInTerminal && !isSwitching ? Visibility.Visible : Visibility.Collapsed;
        switching.Visibility = isSwitching ? Visibility.Visible : Visibility.Collapsed;
        ((ProgressRing)switching.Children[0]).IsActive = isSwitching;
        conversation.Visibility = bottom.Visibility = isInTerminal || isSwitching ? Visibility.Collapsed : Visibility.Visible;
        terminal.Show(isInTerminal ? shown.Id : null);
        if (hasReturned) composer.FocusText();
        surface.IsEnabled = !isSwitching;
        var name = isInTerminal ? ToChat : ToTerminal;
        if (surface.Content is FontIcon icon) icon.Glyph = isInTerminal ? Icons.Chat : Icons.Terminal;
        ToolTipService.SetToolTip(surface, name);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(surface, name);

        title.Text = shown.Title == "" ? "Nuova chat" : shown.Title;
        project.Text = Path.GetFileName(shown.Path.TrimEnd('\\'));
        status.Text = "· " + (f.Flag("isInterrupting") ? "Interruzione…" : state == "waiting" ? "Aspetta una tua risposta" : f.Flag("isBusy") ? "Al lavoro"
            : state switch { "starting" => "Avvio di Claude…", "switching" => "Cambio vista…", "failed" => "Errore", _ => "Pronta" });
        status.Opacity = state == "failed" ? 1 : 0.65;
        if (state == "failed") status.Foreground = Ui.Red(); else status.ClearValue(TextBlock.ForegroundProperty);
        var activity = state == "waiting" ? "waiting" : f.Flag("isBusy") ? "working" : "";
        if (activity != shownMark) { shownMark = activity; mark.Content = Ui.Activity(activity, 11); }

        ShowRequests(shown.Id, f.List("pending").ToList());
        UpdateTasks(shown, f);
        taskArea.Visibility = tasks.Children.Count == 0 ? Visibility.Collapsed : bottom.Visibility;
        composer.Update();
    }

    /// Each request keeps its own controls, so that an answer being prepared is not lost when another one arrives.
    void ShowRequests(string id, List<JsonObject> pending)
    {
        var wanted = pending.Select(p => id + p.Text("id")).ToList();
        foreach (var gone in shownRequests.Keys.Except(wanted).ToList())
        {
            requests.Children.Remove(shownRequests[gone]);
            shownRequests.Remove(gone);
        }
        foreach (var (request, key) in pending.Zip(wanted))
        {
            if (!shownRequests.TryGetValue(key, out var panel))
            {
                shownRequests[key] = panel = new RequestPanel(window);
                requests.Children.Add(panel);
            }
            panel.Show(id, request);
        }
        requestArea.Visibility = pending.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    string shownTasks = "";
    void UpdateTasks(ChatState shown, JsonObject f)
    {
        var all = shown.Id + f["tasks"]?.ToJsonString();
        if (all == shownTasks) return;
        shownTasks = all;
        tasks.Children.Clear();
        foreach (var task in f.List("tasks"))
        {
            string id = task.Text("id"), name = task.Text("title"), outcome = task.Text("outcome");
            var isAgent = task.Text("kind") == "agent";
            var content = Ui.Row(6, Outcome(outcome));
            if (!isAgent) content.Children.Add(Ui.Icon(Icons.Terminal, 13));
            content.Children.Add(Ui.Text(name.Length > 36 ? name[..35] + "…" : name, 13));
            var button = new Button { Content = content, Padding = new Thickness(11, 5, 11, 5), CornerRadius = new CornerRadius(15) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, name);
            ToolTipService.SetToolTip(button, $"{name}: {task.Text("status")}");
            button.Click += (_, _) => window.Dialogs.Run(() => window.ShowBackground(shown.Id, id, isAgent));
            // The fill of a button lets the messages under it through.
            var chip = new Border { Child = button, CornerRadius = button.CornerRadius };
            Ui.Themed(chip, "SolidBackgroundFillColorQuarternaryBrush", b => chip.Background = b);
            tasks.Children.Add(chip);
        }
    }

    static FrameworkElement Outcome(string outcome)
    {
        if (outcome == "running") return new ProgressRing { Width = 12, Height = 12, MinWidth = 12, MinHeight = 12 };
        var icon = Ui.Icon(outcome switch { "succeeded" => Icons.Check, "failed" => Icons.Close, _ => Icons.Stop }, 12);
        if (outcome == "succeeded") icon.Foreground = Ui.Green();
        else if (outcome == "failed") icon.Foreground = Ui.Red();
        else icon.Opacity = 0.65;
        return icon;
    }
}
