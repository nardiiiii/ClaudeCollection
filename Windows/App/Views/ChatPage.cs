using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClaudeCollection.Views;

/// One chat: messages, what Claude asks, and where to write.
sealed partial class ChatPage : Grid
{
    readonly MainWindow window;
    readonly Store store;
    readonly TextBlock title = Ui.Text("", 16, bold: true);
    readonly TextBlock context = Ui.Text("", 12, secondary: true);
    readonly DropDownButton mode = new() { FontSize = 12 }, model = new() { FontSize = 12 };
    readonly StackPanel tasks = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    readonly ConversationView conversation;
    readonly RequestPanel request;
    readonly Composer composer;
    readonly TerminalView terminal;
    readonly StackPanel bottom;
    readonly Button surface;
    ChatState? chat;

    public ChatPage(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        foreach (var height in new[] { Ui.Fit, Ui.Rest, Ui.Fit }) RowDefinitions.Add(new RowDefinition { Height = height });

        var header = Ui.Columns(Ui.Fit, Ui.Rest, Ui.Fit, Ui.Fit, Ui.Fit);
        header.Padding = new Thickness(8, 4, 12, 4);
        header.ColumnSpacing = 6;
        header.Children.Add(Ui.IconButton(Icons.Back, "Torna all'elenco delle chat", () => Run(store.Leave)));
        header.Children.Add(title.At(0, 1));
        header.Children.Add(context.At(0, 2));
        header.Children.Add(Ui.IconButton(Icons.Close, "Chiudi la chat", () => Run(Close), 11).At(0, 4));
        surface = Ui.IconButton(Icons.Terminal, ToTerminal, () => Run(SwitchSurface)).At(0, 3);
        header.Children.Add(surface);
        Children.Add(header);

        conversation = new ConversationView(window);
        terminal = new TerminalView(window);

        request = new RequestPanel(window);
        composer = new Composer(window, () => Run(SwitchSurface));
        mode.Flyout = Menu(FillModes);
        model.Flyout = Menu(FillModels);
        bottom = Ui.Column(8, tasks, request, composer, Ui.Row(6, mode, model));
        bottom.MaxWidth = 860;
        bottom.Margin = new Thickness(20, 4, 20, 14);
        Children.Add(bottom.At(2));
        // Last: programs that read the window, such as Narrator, may stop at a web page.
        Children.Add(conversation.At(1));
        SetRowSpan(terminal, 2);
        Children.Add(terminal.At(1));
        store.ChatEvent += (from, _, _) => { if (from.Id == chat?.Id) Update(); };
    }

    const string ToTerminal = "Passa al terminale incorporato", ToChat = "Torna alla chat";

    static bool IsInTerminal(ChatState chat) => chat.Fields.Text("surface") == "terminal";

    /// The same conversation goes on in Claude Code's own interface, or comes back.
    async Task SwitchSurface(ChatState shown)
    {
        if (IsInTerminal(shown))
        {
            if (shown.Fields.Flag("isBusy") && !await window.Dialogs.Confirm("Tornare alla chat?", "Il lavoro in corso verrà interrotto; la conversazione resta salvata.", "Interrompi e torna")) return;
            await store.Ask(shown.Id, "chat.closeTerminal");
            return;
        }
        try { await store.Ask(shown.Id, "chat.openTerminal"); }
        catch (EngineException e) when (e.Code == "busy")
        {
            if (await window.Dialogs.Confirm("Passare al terminale?", e.Message, "Interrompi e passa")) await store.Ask(shown.Id, "chat.openTerminal", new() { ["confirmed"] = true });
        }
    }

    void Run(Func<ChatState, Task> action)
    {
        if (chat is { } shown) window.Dialogs.Run(() => action(shown));
    }

    public void Show(ChatState? shown)
    {
        if (chat == shown) return;
        chat = shown;
        composer.Show(shown);
        conversation.Show(shown);
        Update();
        if (shown != null && !IsInTerminal(shown)) composer.FocusText();
    }

    public Task CloseTerminals() => terminal.CloseAll();

    public void CloseWebPages()
    {
        terminal.CloseWebPage();
        conversation.CloseWebPage();
    }

    async Task Close(ChatState shown)
    {
        try { await store.CloseChat(shown, false); }
        catch (EngineException e) when (e.Code == "busy")
        {
            if (await window.Dialogs.Confirm("Chiudere la chat?", e.Message, "Interrompi e chiudi")) await store.CloseChat(shown, true);
        }
    }

    void Update()
    {
        if (chat is not { } shown) { request.Show("", null); terminal.Show(null); return; }
        var f = shown.Fields;
        var isInTerminal = IsInTerminal(shown);
        var hasReturned = !isInTerminal && terminal.Visibility == Visibility.Visible;
        terminal.Visibility = isInTerminal ? Visibility.Visible : Visibility.Collapsed;
        conversation.Visibility = bottom.Visibility = isInTerminal ? Visibility.Collapsed : Visibility.Visible;
        terminal.Show(isInTerminal ? shown.Id : null);
        if (hasReturned) composer.FocusText();
        surface.IsEnabled = f.Text("state") != "switching";
        var name = isInTerminal ? ToChat : ToTerminal;
        if (surface.Content is FontIcon icon) icon.Glyph = isInTerminal ? Icons.Chat : Icons.Terminal;
        ToolTipService.SetToolTip(surface, name);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(surface, name);
        title.Text = shown.Title == "" ? "Nuova chat" : shown.Title;
        if (f["context"] is JsonObject used)
        {
            context.Text = $"Contesto {used.Number("percentage"):0}%";
            context.Foreground = used.Flag("isNearlyFull") ? Ui.Orange() : title.Foreground;
        }
        else context.Text = "";
        request.Show(shown.Id, f.List("pending").FirstOrDefault());
        var current = f["mode"] as JsonObject ?? [];
        mode.Content = current.Text("label");
        if (current.Flag("skipsEveryRequest")) mode.Foreground = Ui.Red(); else mode.ClearValue(Control.ForegroundProperty);
        model.Content = (f["model"] as JsonObject ?? []).Text("name") is { Length: > 0 } inUse ? inUse : "Modello";
        model.IsEnabled = f.List("models").Any();
        UpdateTasks(shown, f);
        composer.Update();
    }

    string shownTasks = "";
    void UpdateTasks(ChatState shown, JsonObject f)
    {
        var state = shown.Id + f["tasks"]?.ToJsonString();
        if (state == shownTasks) return;
        shownTasks = state;
        tasks.Children.Clear();
        foreach (var task in f.List("tasks"))
        {
            var id = task.Text("id");
            var isAgent = task.Text("kind") == "agent";
            var content = Ui.Row(6);
            if (task.Text("outcome") == "running") content.Children.Add(new ProgressRing { Width = 12, Height = 12, MinWidth = 12, MinHeight = 12 });
            var label = Ui.Text(task.Text("title"), 12);
            label.MaxWidth = 220;
            content.Children.Add(label);
            var button = new Button { Content = content, Padding = new Thickness(8, 3, 8, 3) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, task.Text("title"));
            button.Click += (_, _) => window.Dialogs.Run(() => window.ShowBackground(shown.Id, id, isAgent));
            tasks.Children.Add(button);
        }
        tasks.Visibility = tasks.Children.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    static MenuFlyout Menu(Action<MenuFlyout> fill)
    {
        var menu = new MenuFlyout();
        menu.Opening += (_, _) => { menu.Items.Clear(); fill(menu); };
        return menu;
    }

    void FillModes(MenuFlyout menu)
    {
        if (chat is not { } shown) return;
        foreach (var m in shown.Fields.List("modes"))
        {
            var value = m.Text("value");
            var item = new RadioMenuFlyoutItem { Text = m.Text("label"), GroupName = "mode", IsChecked = value == (shown.Fields["mode"] as JsonObject)?.Text("value") };
            item.Click += (_, _) => window.Dialogs.Run(() => store.Ask(shown.Id, "chat.setMode", new() { ["mode"] = value }));
            menu.Items.Add(item);
        }
    }

    void FillModels(MenuFlyout menu)
    {
        if (chat is not { } shown) return;
        foreach (var m in shown.Fields.List("models").OrderBy(m => m.Flag("isSecondary")))
        {
            var value = m.Text("value");
            var item = new RadioMenuFlyoutItem { Text = m.Text("name"), GroupName = "model", IsChecked = value == (shown.Fields["model"] as JsonObject)?.Text("value") };
            item.Click += (_, _) => window.Dialogs.Run(() => store.Ask(shown.Id, "chat.setModel", new() { ["model"] = value }));
            menu.Items.Add(item);
        }
    }
}
