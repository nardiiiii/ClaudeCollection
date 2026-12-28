using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Windows.Storage.Pickers;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Streams;
using Windows.System;
using Windows.UI.Core;

namespace ClaudeCollection.Views;

/// Where the user writes: attachments, text, and one row with context, consent mode and model.
sealed partial class Composer : Grid
{
    const double RowHeight = 30, ToolSize = 32, Inset = 8;
    readonly MainWindow window;
    readonly Store store;
    readonly TextBox text = new()
    {
        AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 180, PlaceholderText = "Messaggio per Claude",
        BorderThickness = new Thickness(0), Padding = new Thickness(Inset, 6, Inset, 6), MinHeight = 34,
    };
    readonly Button send, stop;
    readonly Button context = Ui.Subtle(new Button { Padding = new Thickness(8, 0, 8, 0), Height = ToolSize, FontSize = 13 });
    readonly DropDownButton mode = Ui.Subtle(new DropDownButton { Padding = new Thickness(8, 0, 8, 0), Height = ToolSize }), model = Ui.Subtle(new DropDownButton { Padding = new Thickness(8, 0, 8, 0), Height = ToolSize, FontSize = 13 });
    readonly Func<Task> switchSurface;
    /// A message of the user has just entered the conversation; not those that leave the queue by themselves.
    public event Action<ChatState>? Sent;
    readonly StackPanel attachments = Ui.Row(8), queued = Ui.Column(0), warning;
    readonly TextBlock queueTitle = Ui.Text("", 12, secondary: true);
    readonly StackPanel queueBox;
    string shownQueue = "";
    readonly ScrollViewer attachmentRow;
    readonly TextBlock hint = Ui.Text("", 12, secondary: true);
    readonly Canvas above = new() { Height = 0 };
    readonly ListView commands = new() { SelectionMode = ListViewSelectionMode.Single, IsItemClickEnabled = true, Padding = new Thickness(4) };
    readonly Border commandBox = new() { CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), Visibility = Visibility.Collapsed };
    readonly ContentControl commandStatus = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    List<JsonObject> found = [];
    ChatState? chat;
    bool isLoading, isSending, isDismissed, isComplete;
    int search;
    /// How many messages back the user has gone with the arrows; 0 while writing. Counted from the end, because older messages can still arrive.
    int recalled;
    string recalledText = "", beforeRecall = "";

    static SolidColorBrush Clear() => new(Microsoft.UI.Colors.Transparent);

    /// `switchSurface` moves the chat to the terminal.
    public Composer(MainWindow window, Func<Task> switchSurface)
    {
        this.switchSurface = switchSurface;
        this.window = window;
        store = window.Store;

        // Without the frame of a text box: the frame is the one around everything.
        foreach (var key in new[] { "TextControlBackground", "TextControlBackgroundPointerOver", "TextControlBackgroundFocused", "TextControlBorderBrush", "TextControlBorderBrushPointerOver", "TextControlBorderBrushFocused" }) text.Resources[key] = Clear();
        text.Resources["TextControlBorderThemeThicknessFocused"] = new Thickness(0);
        ScrollViewer.SetVerticalScrollBarVisibility(text, ScrollBarVisibility.Auto);

        var alarm = Ui.Icon(Icons.Warning);
        var alarmText = Ui.Text("La tua configurazione esegue ogni azione senza chiedere il permesso.", 13, wrap: true);
        alarm.Foreground = alarmText.Foreground = Ui.Orange();
        warning = Ui.Row(6, alarm, alarmText);
        attachmentRow = new ScrollViewer { Content = attachments, HorizontalScrollMode = ScrollMode.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };

        var attach = Ui.Subtle(Tool(Ui.IconButton(Icons.Attach, "Allega file", size: 16)));
        ToolTipService.SetToolTip(attach, "Allega file (puoi anche trascinarli o incollarli)");
        // Windows has no window that picks files and folders together.
        var kinds = new MenuFlyout();
        kinds.Items.Add(Ui.Item("File…", () => window.Dialogs.Run(PickFiles), Icons.File));
        kinds.Items.Add(Ui.Item("Cartella…", () => window.Dialogs.Run(PickFolder), Icons.Folder));
        attach.Flyout = kinds;

        send = Tool(Ui.IconButton(Icons.Up, "Invia (Invio)", Send));
        send.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        send.ClearValue(Control.BackgroundProperty);
        ToolTipService.SetToolTip(send, "Invia (Invio), a capo (Maiusc+Invio)");
        stop = Tool(Ui.IconButton(Icons.Stop, "Interrompi", Interrupt));
        mode.Flyout = Menu(FillModes);
        model.Flyout = Menu(FillModels);
        ToolTipService.SetToolTip(model, "Modello di Claude per questa chat");
        ToolTipService.SetToolTip(context, "Quanto della conversazione Claude può ancora tenere a mente");
        context.Click += (_, _) => ShowContext();
        hint.TextWrapping = TextWrapping.Wrap;
        hint.TextTrimming = TextTrimming.None;

        queueBox = Ui.Column(4, queueTitle, new ScrollViewer { Content = queued, MaxHeight = 4 * RowHeight, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        queueBox.Visibility = Visibility.Collapsed;

        var tools = Ui.Columns(Ui.Fit, Ui.Fit, Ui.Rest, Ui.Fit, Ui.Fit, Ui.Fit, Ui.Fit);
        tools.ColumnSpacing = 4;
        foreach (var (control, column) in new (FrameworkElement, int)[] { (attach, 0), (context, 1), (hint, 2), (mode, 3), (model, 4), (stop, 5), (send, 6) }) tools.Children.Add(control.At(0, column));

        // In line with the text, which has the same room inside.
        foreach (var part in new FrameworkElement[] { warning, queueBox, attachmentRow }) part.Margin = new Thickness(Inset, 4, Inset, 0);
        var box = new Border { CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1), Padding = new Thickness(8, 6, 8, 8), Child = Ui.Column(4, warning, queueBox, attachmentRow, text, tools) };
        // The text box has no frame of its own to tell that it has the focus.
        var isFocused = false;
        void Outline() => box.BorderBrush = isFocused ? Ui.Tint(120) : (Brush)Application.Current.Resources["ControlStrokeColorDefaultBrush"];
        Outline();
        box.ActualThemeChanged += (_, _) => Outline();
        text.GotFocus += (_, _) => { isFocused = true; Outline(); };
        text.LostFocus += (_, _) => { isFocused = false; Outline(); };
        Ui.Themed(box, "SolidBackgroundFillColorQuarternaryBrush", b => box.Background = b);
        RowDefinitions.Add(new RowDefinition { Height = Ui.Fit });
        RowDefinitions.Add(new RowDefinition { Height = Ui.Fit });
        Children.Add(box.At(1));

        // Over the conversation, so that opening the list does not move the messages.
        var layers = new Grid();
        layers.Children.Add(commands);
        layers.Children.Add(commandStatus);
        commandBox.Child = layers;
        Ui.Themed(commandBox, "SolidBackgroundFillColorBaseBrush", b => commandBox.Background = b);
        Ui.Themed(commandBox, "SurfaceStrokeColorDefaultBrush", b => commandBox.BorderBrush = b);
        var row = new Style(typeof(ListViewItem));
        row.Setters.Add(new Setter(MinHeightProperty, RowHeight));
        row.Setters.Add(new Setter(HeightProperty, RowHeight));
        row.Setters.Add(new Setter(Control.PaddingProperty, new Thickness(10, 0, 10, 0)));
        row.Setters.Add(new Setter(Control.HorizontalContentAlignmentProperty, HorizontalAlignment.Stretch));
        commands.ItemContainerStyle = row;
        above.Children.Add(commandBox);
        Children.Add(above.At(0));
        SizeChanged += (_, e) => commandBox.Width = e.NewSize.Width;

        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(text, "Messaggio");
        text.PreviewKeyDown += KeyPressed;
        text.TextChanged += (_, _) => TextChanged();
        text.SelectionChanged += (_, _) => { if (commandBox.Visibility == Visibility.Visible) Search(); };
        text.Paste += Paste;
        commands.ItemClick += (_, e) => Choose(commands.Items.IndexOf(e.ClickedItem));
    }

    static Button Tool(Button button)
    {
        button.Width = button.Height = ToolSize;
        button.MinWidth = button.MinHeight = 0;
        button.Padding = new Thickness(0);
        button.CornerRadius = new CornerRadius(8);
        button.Background = Ui.Tint(32);
        return button;
    }

    /// Later, when a dialog that is closing has given the focus back.
    public void FocusText() => DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => text.Focus(FocusState.Programmatic));

    public void Show(ChatState? shown)
    {
        chat = shown;
        isLoading = true;
        text.Text = shown?.Draft ?? "";
        text.SelectionStart = text.Text.Length;
        recalled = 0;
        isLoading = isDismissed = false;
        CloseCommands();
        ShowAttachments();
        Update();
    }

    bool HasDraft => text.Text.Trim() != "" || chat?.Attachments.Count > 0;

    public void Update()
    {
        var f = chat?.Fields ?? [];
        var state = f.Text("state");
        bool isRunning = state is "working" or "waiting", canSend = f.Flag("canSend"), canQueue = f.Flag("canQueue");
        stop.Visibility = isRunning ? Visibility.Visible : Visibility.Collapsed;
        stop.IsEnabled = f.Flag("canInterrupt");
        ToolTipService.SetToolTip(stop, state == "working" ? "Interrompi la risposta (Esc)" : "Interrompi la risposta");
        send.Visibility = isRunning && !HasDraft ? Visibility.Collapsed : Visibility.Visible;
        send.IsEnabled = !isSending && (canSend || canQueue) && HasDraft;
        ToolTipService.SetToolTip(send, canQueue ? "Metti in coda (Invio), a capo (Maiusc+Invio)" : "Invia (Invio), a capo (Maiusc+Invio)");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(send, canQueue ? "Metti in coda (Invio)" : "Invia (Invio)");
        var suggestion = f.Text("suggestion");
        text.PlaceholderText = suggestion != "" ? suggestion : "Messaggio per Claude";
        hint.Text = HasDraft && canQueue ? "Claude lo leggerà al prossimo passo." : text.Text == "" && suggestion != "" ? "Tab per inserire il suggerimento." : "";
        ShowQueue(f.List("queue").ToList(), canSend, f.Flag("isInterrupting"));

        var current = f["mode"] as JsonObject ?? [];
        warning.Visibility = current.Flag("skipsEveryRequest") ? Visibility.Visible : Visibility.Collapsed;
        mode.Content = Ui.Icon(Icons.For(current.Text("symbol")));
        var name = ModeName(current);
        ToolTipService.SetToolTip(mode, $"Permessi: {name}. Che cosa Claude può fare senza chiedere, in questa chat");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(mode, $"Modalità di consenso: {name}");
        model.Content = (f["model"] as JsonObject ?? []).Text("name") is { Length: > 0 } inUse ? inUse : "Modello";
        model.Visibility = f.List("models").Any() ? Visibility.Visible : Visibility.Collapsed;

        if (f["context"] is JsonObject used)
        {
            var isFull = used.Flag("isNearlyFull");
            var label = Ui.Row(4);
            if (isFull) label.Children.Add(Ui.Icon(Icons.Warning, 12));
            label.Children.Add(Ui.Text($"Contesto {used.Number("percentage"):0}%", 13, secondary: !isFull));
            if (isFull) context.Foreground = Ui.Orange(); else context.ClearValue(Control.ForegroundProperty);
            context.Content = label;
            context.Visibility = Visibility.Visible;
        }
        else context.Visibility = Visibility.Collapsed;
    }

    /// The messages Claude has not read yet. After an interruption or an error they stay until the user goes on.
    void ShowQueue(List<JsonObject> messages, bool isPaused, bool isInterrupting)
    {
        // Built again only when needed: a row that is replaced would lose the click in progress.
        var mark = $"{chat?.Id} {isPaused} {isInterrupting} {string.Join(' ', messages.Select(m => m.Text("id") + m.Flag("isRequested")))}";
        if (mark == shownQueue) return;
        shownQueue = mark;
        queueBox.Visibility = messages.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        queueTitle.Text = isPaused ? "In coda, in pausa" : "In coda";
        queued.Children.Clear();
        if (chat is not { } shown) return;
        foreach (var message in messages)
        {
            var id = message.Text("id");
            void Ask(string method, Action? then = null) => window.Dialogs.Run(async () => { await store.Ask(shown.Id, method, new() { ["message"] = id }); then?.Invoke(); });
            var row = Ui.Columns(Ui.Fit, Ui.Rest, Ui.Fit, Ui.Fit);
            row.ColumnSpacing = 6;
            row.Height = RowHeight;
            row.Children.Add(Ui.Icon(Icons.History, 12));
            var title = Ui.Text(message.Text("text").ReplaceLineEndings(" "), 13);
            ToolTipService.SetToolTip(title, message.Text("text"));
            row.Children.Add(title.At(0, 1));
            var isRequested = message.Flag("isRequested");
            // While Claude works the message enters the conversation later.
            var now = Ui.Subtle(Ui.Button(isRequested ? "Invio…" : "Invia subito", () => Ask("chat.sendQueued", isPaused ? () => Sent?.Invoke(shown) : null)));
            now.IsEnabled = !isRequested && !isInterrupting;
            now.FontSize = 13;
            now.MinHeight = 0;
            now.Padding = new Thickness(8, 2, 8, 3);
            ToolTipService.SetToolTip(now, isPaused ? "Invia il messaggio" : "Interrompe ciò che Claude sta facendo e gli fa leggere subito il messaggio");
            row.Children.Add(now.At(0, 2));
            row.Children.Add(Ui.IconButton(Icons.Close, "Togli dalla coda", () => Ask("chat.unqueue"), 12).At(0, 3));
            queued.Children.Add(row);
        }
    }

    void TextChanged()
    {
        if (chat != null && !isLoading)
        {
            // Claude Code starts while the user writes, so that the answer comes sooner.
            if (chat.Draft == "" && text.Text != "") Prepare(chat);
            chat.Draft = text.Text;
        }
        // Once changed, a recalled message is a new one.
        if (recalled > 0 && Lines(text.Text) != Lines(recalledText)) recalled = 0;
        if (!text.Text.StartsWith('/')) isDismissed = false;
        Update();
        Search();
    }

    async void Prepare(ChatState to)
    {
        try { await store.Ask(to.Id, "chat.prepare"); }
        catch (EngineException) { } // sending will say what is wrong
    }

    // Context, consent mode and model

    void ShowContext()
    {
        if (chat is not { } shown || shown.Fields["context"] is not JsonObject used) return;
        double tokens = used.Number("used"), capacity = used.Number("capacity");
        var isFull = used.Flag("isNearlyFull");
        var bar = new ProgressBar { Value = Math.Min(tokens, capacity), Maximum = Math.Max(1, capacity) };
        if (isFull) bar.Foreground = Ui.Orange();
        var panel = Ui.Column(10, Ui.Text("Contesto", 15, bold: true), bar, Ui.Text($"{tokens:N0} token su {capacity:N0}"));
        if (used.Text("model") is { Length: > 0 } name) panel.Children.Add(Ui.Text($"Modello: {name}", secondary: true, wrap: true));
        if (isFull) panel.Children.Add(Ui.Text("Il contesto è quasi pieno. Puoi compattare la conversazione o iniziarne una nuova.", wrap: true));
        panel.Width = 320;
        var flyout = new Flyout { Content = panel };
        var compact = Ui.Button("Compatta la conversazione", () => { flyout.Hide(); window.Dialogs.Run(async () => { await store.Ask(shown.Id, "chat.send", new() { ["text"] = "/compact", ["files"] = new JsonArray() }); Sent?.Invoke(shown); }); });
        compact.IsEnabled = shown.Fields.Flag("canSend");
        panel.Children.Add(Ui.Row(8, compact, Ui.Button("Nuova chat", () => { flyout.Hide(); window.Dialogs.Run(() => window.Launch(shown.Path)); })));
        flyout.ShowAt(context);
    }

    static MenuFlyout Menu(Action<MenuFlyout> fill)
    {
        var menu = new MenuFlyout();
        menu.Opening += (_, _) => { menu.Items.Clear(); fill(menu); };
        return menu;
    }

    static string ModeName(JsonObject mode) => mode.Text("label") + (mode.Flag("isConfigured") ? " (dalla tua configurazione)" : "");

    void FillModes(MenuFlyout menu)
    {
        if (chat is not { } shown) return;
        var current = shown.Fields["mode"] as JsonObject ?? [];
        if (current.Flag("isConfigured"))
        {
            // In use, but not offered as a choice.
            menu.Items.Add(new RadioMenuFlyoutItem { Text = ModeName(current), GroupName = "mode", IsChecked = true, IsEnabled = false, Icon = Ui.Icon(Icons.For(current.Text("symbol"))) });
            menu.Items.Add(new MenuFlyoutSeparator());
        }
        foreach (var m in shown.Fields.List("modes"))
        {
            var value = m.Text("value");
            var item = new RadioMenuFlyoutItem { Text = m.Text("label"), GroupName = "mode", IsChecked = value == current.Text("value"), Icon = Ui.Icon(Icons.For(m.Text("symbol"))) };
            item.Click += (_, _) => window.Dialogs.Run(() => store.Ask(shown.Id, "chat.setMode", new() { ["mode"] = value }));
            menu.Items.Add(item);
        }
    }

    void FillModels(MenuFlyout menu)
    {
        if (chat is not { } shown) return;
        RadioMenuFlyoutItem Item(JsonObject m)
        {
            var value = m.Text("value");
            var item = new RadioMenuFlyoutItem
            {
                Text = m.Flag("isDefault") ? $"Predefinito ({m.Text("name")})" : m.Text("name"), GroupName = "model",
                IsChecked = value == (shown.Fields["model"] as JsonObject)?.Text("value"),
            };
            item.Click += (_, _) => window.Dialogs.Run(() => store.Ask(shown.Id, "chat.setModel", new() { ["model"] = value }));
            return item;
        }
        var all = shown.Fields.List("models").ToList();
        foreach (var m in all.Where(m => !m.Flag("isSecondary"))) menu.Items.Add(Item(m));
        if (!all.Any(m => m.Flag("isSecondary"))) return;
        var others = new MenuFlyoutSubItem { Text = "Altri modelli" };
        foreach (var m in all.Where(m => m.Flag("isSecondary"))) others.Items.Add(Item(m));
        menu.Items.Add(others);
    }

    // Keys

    void KeyPressed(object sender, KeyRoutedEventArgs e)
    {
        static bool IsDown(VirtualKey key) => InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);
        bool isShift = IsDown(VirtualKey.Shift), isPlain = !isShift && !IsDown(VirtualKey.Control) && !IsDown(VirtualKey.Menu);
        var isListOpen = commandBox.Visibility == Visibility.Visible;
        var hasChoice = isListOpen && found.Count > 0;
        switch (e.Key)
        {
            case VirtualKey.Enter when !isShift:
                e.Handled = true;
                if (e.KeyStatus.WasKeyDown) break; // held down, it must not send twice
                if (hasChoice && !IsComplete()) Choose(commands.SelectedIndex); else Send();
                break;
            case VirtualKey.Tab when hasChoice && isPlain:
                e.Handled = true;
                Choose(commands.SelectedIndex);
                break;
            case VirtualKey.Tab or VirtualKey.Right when isPlain && text.Text == "" && chat?.Fields.Text("suggestion") is { Length: > 0 } suggestion:
                e.Handled = true;
                text.Text = suggestion;
                text.SelectionStart = text.Text.Length;
                break;
            case VirtualKey.Up or VirtualKey.Down when hasChoice && isPlain:
                e.Handled = true;
                commands.SelectedIndex = Math.Clamp(commands.SelectedIndex + (e.Key == VirtualKey.Up ? -1 : 1), 0, found.Count - 1);
                commands.ScrollIntoView(commands.SelectedItem);
                break;
            case VirtualKey.Up when isPlain && !isListOpen && Recall(true): e.Handled = true; break;
            case VirtualKey.Down when isPlain && !isListOpen && Recall(false): e.Handled = true; break;
            case VirtualKey.Escape when isListOpen:
                e.Handled = true;
                isDismissed = true;
                CloseCommands();
                break;
            // Only while Claude works: while it waits, Esc would throw away the answer being prepared.
            case VirtualKey.Escape when chat?.Fields.Text("state") == "working" && chat.Fields.Flag("canInterrupt"):
                e.Handled = true;
                Interrupt();
                break;
        }
    }

    /// The first word is already a whole command: Enter sends it. The list may still be the one of the previous letter, so its names are compared too.
    bool IsComplete()
    {
        var word = Lines(text.Text).Split(' ', '\n', '\t')[0];
        return isComplete || found.Any(c => "/" + c.Text("name") == word);
    }

    /// Windows uses its own line endings in text boxes.
    static string Lines(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n');

    /// Rows are counted as they appear, including where long text wraps.
    bool IsOnEdgeRow(bool first)
    {
        if (text.SelectionLength > 0) return false;
        if (text.Text == "") return true;
        double Top(int index) => text.GetRectFromCharacterIndex(Math.Min(index, text.Text.Length - 1), index >= text.Text.Length).Top;
        return Math.Abs(Top(text.SelectionStart) - Top(first ? 0 : text.Text.Length)) < 4;
    }

    /// False when the arrow should just move the cursor.
    bool Recall(bool older)
    {
        if (chat is not { } shown || !older && recalled == 0 || !IsOnEdgeRow(older)) return false;
        var sent = new List<string>();
        foreach (var (_, message) in shown.Sent) if (sent.LastOrDefault() != message) sent.Add(message);
        var next = recalled + (older ? 1 : -1);
        // Ahead of time, so that the next press finds something.
        if (older && next >= sent.Count && shown.Fields.Flag("hasOlder")) LoadOlder(shown);
        if (next > sent.Count) return recalled > 0;
        if (recalled == 0) beforeRecall = text.Text;
        recalled = next;
        recalledText = next == 0 ? beforeRecall : sent[^next];
        text.Text = recalledText;
        text.SelectionStart = text.Text.Length;
        return true;
    }

    async void LoadOlder(ChatState from)
    {
        try { await store.Ask(from.Id, "chat.loadOlder"); }
        catch (EngineException) { }
    }

    void Send()
    {
        if (chat is not { } to || !send.IsEnabled || isSending) return;
        window.Dialogs.Run(async () =>
        {
            isSending = true;
            Update();
            try
            {
                var (draft, files) = (text.Text, to.Attachments.ToList());
                var isQueued = to.Fields.Flag("canQueue");
                await store.Ask(to.Id, "chat.send", new() { ["text"] = Lines(draft), ["files"] = files.Array() });
                if (!isQueued) Sent?.Invoke(to);
                to.Fields.Remove("suggestion"); // or it would show again until the engine says it is gone
                // Only now, so that a refused message is not lost; and not what was written or attached in the meantime.
                if (to.Draft == draft) to.Draft = "";
                to.Attachments.RemoveAll(files.Contains);
                if (chat == to) Show(to);
            }
            catch (EngineException e) when (e.Code == "terminalOnly") { await OfferTerminal(e.Message); }
            finally { isSending = false; Update(); }
        });
    }

    async Task OfferTerminal(string message)
    {
        if (await window.Dialogs.Confirm("Questo comando funziona solo nel terminale", message, "Apri il terminale incorporato")) await switchSurface();
    }

    void Interrupt()
    {
        if (chat is { } shown) window.Dialogs.Run(() => store.Ask(shown.Id, "chat.interrupt"));
    }

    // The "/" list

    async void Search()
    {
        var mine = ++search;
        if (chat is not { } shown || isDismissed || recalled > 0 || !text.Text.StartsWith('/')) { CloseCommands(); return; }
        try
        {
            var result = await store.Ask(shown.Id, "composer.search", new() { ["text"] = Lines(text.Text), ["cursor"] = text.SelectionStart });
            if (mine != search) return;
            isComplete = result["exact"] is JsonObject;
            if (!result.Flag("open")) { CloseCommands(); return; }
            Fill(result.List("commands").ToList(), result.Flag("loading"));
        }
        catch (EngineException) { if (mine == search) CloseCommands(); }
    }

    void Fill(List<JsonObject> results, bool isLoadingCommands)
    {
        var chosen = found.ElementAtOrDefault(commands.SelectedIndex)?.Text("name");
        var isSame = results.Select(c => c.Text("name")).SequenceEqual(found.Select(c => c.Text("name")));
        found = results;
        if (!isSame)
        {
            commands.Items.Clear();
            foreach (var command in found) commands.Items.Add(CommandRow(command));
        }
        commands.SelectedIndex = found.Count == 0 ? -1 : isSame ? Math.Max(0, found.FindIndex(c => c.Text("name") == chosen)) : 0;
        commandStatus.Content = found.Count > 0 ? null : isLoadingCommands
            ? Ui.Row(8, new ProgressRing { Width = 14, Height = 14, MinWidth = 14, MinHeight = 14 }, Ui.Text("Carico i comandi…", secondary: true))
            : Ui.Text("Nessun comando corrisponde. Puoi inviare comunque il messaggio.", secondary: true);
        var height = Math.Clamp(found.Count, 1, 8) * RowHeight + 10;
        commandBox.Height = height;
        Canvas.SetTop(commandBox, -height - 6);
        commandBox.Visibility = Visibility.Visible;
    }

    static Grid CommandRow(JsonObject command)
    {
        var line = Ui.Columns(Ui.Fit, Ui.Fit, Ui.Rest, Ui.Fit, Ui.Fit);
        line.ColumnSpacing = 6;
        line.Children.Add(Ui.Text("/" + command.Text("name"), 14, bold: true));
        var argument = Ui.Text(command.Text("argumentHint"), 14, secondary: true);
        argument.MaxWidth = 180;
        line.Children.Add(argument.At(0, 1));
        line.Children.Add(Ui.Text(command.Text("description").ReplaceLineEndings(" "), 14, secondary: true).At(0, 2));
        if (command.Flag("isTerminalOnly")) line.Children.Add(Ui.Row(4, Ui.Icon(Icons.Terminal, 12), Ui.Text("Solo nel terminale", 12, secondary: true)).At(0, 3));
        line.Children.Add(Ui.Text(command.Text("origin"), 12, secondary: true).At(0, 4));
        return line;
    }

    void Choose(int index)
    {
        if (index < 0 || index >= found.Count) return;
        var command = found[index];
        if (command.Flag("isTerminalOnly"))
        {
            CloseCommands();
            window.Dialogs.Run(() => OfferTerminal($"Nel terminale incorporato prosegue questa stessa conversazione: lì potrai scrivere /{command.Text("name")}."));
            return;
        }
        // What follows the first word stays.
        var rest = text.Text.SkipWhile(c => !char.IsWhiteSpace(c)).SkipWhile(c => c == ' ').ToArray();
        var written = "/" + command.Text("name") + " ";
        text.Text = written + new string(rest);
        text.SelectionStart = written.Length;
        CloseCommands();
        FocusText();
    }

    void CloseCommands()
    {
        search++;
        commandBox.Visibility = Visibility.Collapsed;
        found = [];
        isComplete = false;
        commands.Items.Clear();
    }

    // Attachments: they are linked, only pasted pictures are saved

    async Task PickFiles()
    {
        var files = await new FileOpenPicker(window.AppWindow.Id) { FileTypeFilter = { "*" }, CommitButtonText = "Allega" }.PickMultipleFilesAsync();
        Attach(files.Select(f => f.Path));
    }

    async Task PickFolder()
    {
        if (await new FolderPicker(window.AppWindow.Id) { CommitButtonText = "Allega" }.PickSingleFolderAsync() is { } folder) Attach([folder.Path]);
    }

    public void Attach(IEnumerable<string> paths)
    {
        if (chat is not { } to) return;
        foreach (var path in paths) if (path != "" && !to.Attachments.Contains(path)) to.Attachments.Add(path);
        ShowAttachments();
        Update();
        FocusText();
    }

    void ShowAttachments()
    {
        attachments.Children.Clear();
        attachmentRow.Visibility = chat?.Attachments.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (chat is not { } shown) return;
        foreach (var path in shown.Attachments) attachments.Children.Add(Attachments.Show(window, path, () => { shown.Attachments.Remove(path); ShowAttachments(); Update(); }));
    }

    void Paste(object sender, TextControlPasteEventArgs e)
    {
        var content = Clipboard.GetContent();
        if (content.Contains(StandardDataFormats.StorageItems))
        {
            e.Handled = true;
            window.Dialogs.Run(async () => Attach((await content.GetStorageItemsAsync()).Select(i => i.Path)));
        }
        else if (content.Contains(StandardDataFormats.Bitmap) && !content.Contains(StandardDataFormats.Text))
        {
            e.Handled = true;
            window.Dialogs.Run(async () => Attach([await SavePicture(content)]));
        }
    }

    static async Task<string> SavePicture(DataPackageView content)
    {
        var folder = Directory.CreateDirectory(Path.Combine(Log.Folder, "Allegati")).FullName;
        var path = Path.Combine(folder, $"Immagine {DateTime.Now:yyyy-MM-dd HH.mm.ss.fff}.png");
        using var source = await (await content.GetBitmapAsync()).OpenReadAsync();
        var decoder = await Windows.Graphics.Imaging.BitmapDecoder.CreateAsync(source);
        using var picture = await decoder.GetSoftwareBitmapAsync();
        using var target = new InMemoryRandomAccessStream();
        var encoder = await Windows.Graphics.Imaging.BitmapEncoder.CreateAsync(Windows.Graphics.Imaging.BitmapEncoder.PngEncoderId, target);
        encoder.SetSoftwareBitmap(picture);
        await encoder.FlushAsync();
        target.Seek(0);
        await using var file = File.Create(path);
        await target.AsStreamForRead().CopyToAsync(file);
        return path;
    }
}
