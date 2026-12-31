using System.Globalization;
using System.Runtime.InteropServices;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;

namespace ClaudeCollection.Views;

/// The saved chats of a project, grouped by day: beside the project, and beside an open chat when compact.
sealed partial class ChatList : Grid
{
    sealed record Saved(string Id, string Title, string LastPrompt, double Date);

    /// A heading, or a chat with its place in its card.
    sealed record Entry(string? Heading, Saved? Chat, string? Activity, bool IsCurrent, bool IsFirst, bool IsLast)
    {
        /// What Windows reads aloud.
        public override string ToString() => Heading ?? Chat?.Title ?? "";
    }

    readonly MainWindow window;
    readonly Store store;
    readonly bool isCompact;
    readonly Action? onOpen;
    readonly AutoSuggestBox filter = new() { PlaceholderText = "Filtra chat", QueryIcon = new SymbolIcon(Symbol.Find) };
    readonly ListView list;
    readonly Border empty = new() { Margin = new Thickness(0, 24, 0, 0) };
    readonly ProgressRing ring = new() { Width = 16, Height = 16 };
    readonly StackPanel loading;
    readonly TextBlock notice = Ui.Text("", secondary: true, wrap: true);
    string? path;
    /// Null until the chats of the project have been read.
    List<Saved>? saved;
    string? failure;
    bool reading;
    int request;
    DateTime lastOpen = DateTime.MinValue;

    public ChatList(MainWindow window, bool isCompact = false, Action? onOpen = null)
    {
        this.window = window;
        this.isCompact = isCompact;
        this.onOpen = onOpen;
        store = window.Store;
        RowDefinitions.Add(new RowDefinition { Height = Ui.Fit });
        RowDefinitions.Add(new RowDefinition { Height = Ui.Rest });

        filter.Margin = new Thickness(0, 0, 0, 12);
        filter.TextChanged += (_, e) => { if (e.Reason == AutoSuggestionBoxTextChangeReason.UserInput) Rebuild(); };
        Children.Add(filter.At(0));

        list = new ListView
        {
            ItemContainerTransitions = [], // the whole list is replaced at every change: it would slide in again
            SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true,
            ItemTemplate = (DataTemplate)XamlReader.Load("<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid/></DataTemplate>"),
        };
        list.ContainerContentChanging += Fill;
        list.ItemClick += (_, e) => { if (e.ClickedItem is Entry { Chat: { } chat }) Open(chat); };

        loading = Ui.Row(8, ring, Ui.Text("Lettura delle chat…", secondary: true));
        loading.HorizontalAlignment = HorizontalAlignment.Center;
        loading.Margin = new Thickness(0, 24, 0, 0);

        notice.Margin = new Thickness(0, 12, 0, 0);
        var body = new Grid();
        body.Children.Add(list);
        body.Children.Add(empty);
        body.Children.Add(loading);
        body.Children.Add(notice);
        Children.Add(body.At(1));

        // Compact lists are made many times: they listen only while on screen.
        Loaded += (_, _) => { store.ChatListChanged += ListChanged; store.OpenChatsChanged += Rebuild; };
        Unloaded += (_, _) => { store.ChatListChanged -= ListChanged; store.OpenChatsChanged -= Rebuild; };
    }

    public void Show(string? project)
    {
        if (!Store.Same(project, path))
        {
            saved = null;
            failure = null;
            list.ItemsSource = null;
            filter.Text = "";
        }
        path = project;
        if (project == null) { Rebuild(); return; }
        _ = Load();
    }

    void ListChanged()
    {
        if (path != null) _ = Load();
    }

    async Task Load()
    {
        if (path is not { } project) return;
        var mine = ++request;
        reading = true;
        failure = null;
        Rebuild();
        try
        {
            var found = await store.Engine.Ask("chats.list", new() { ["path"] = project });
            if (mine != request) return;
            saved = found.List("chats").Select(c => new Saved(c.Text("id"), c.Text("title"), c.Text("lastPrompt"), c.Number("date"))).ToList();
        }
        catch (EngineException e)
        {
            if (mine != request) return;
            failure = e.Message;
        }
        finally { if (mine == request) reading = false; }
        Rebuild();
    }

    /// Filters, groups and shows the chats again; the list keeps its place when nothing changed.
    void Rebuild()
    {
        var all = saved ?? [];
        var query = filter.Text;
        var shown = all.Where(c => query == "" || c.Title.Contains(query, StringComparison.CurrentCultureIgnoreCase)
            || c.LastPrompt.Contains(query, StringComparison.CurrentCultureIgnoreCase)).ToList();
        var entries = Entries(shown);
        if (list.ItemsSource is not List<Entry> current || !current.SequenceEqual(entries)) list.ItemsSource = entries;
        Paint(all.Count, shown.Count, query);
    }

    void Paint(int total, int shown, string query)
    {
        var isLoading = reading && saved == null;
        loading.Visibility = isLoading ? Visibility.Visible : Visibility.Collapsed;
        ring.IsActive = isLoading;

        var none = saved is { Count: 0 } && failure == null;
        empty.Visibility = none ? Visibility.Visible : Visibility.Collapsed;
        if (none) empty.Child = EmptyState();

        filter.Visibility = total > 4 ? Visibility.Visible : Visibility.Collapsed;
        filter.HorizontalAlignment = isCompact ? HorizontalAlignment.Stretch : HorizontalAlignment.Right;
        filter.MaxWidth = isCompact ? double.PositiveInfinity : 200;

        list.Visibility = total > 0 && shown > 0 ? Visibility.Visible : Visibility.Collapsed;
        notice.Text = failure ?? (total > 0 && shown == 0 ? $"Nessuna chat corrisponde a “{query}”." : "");
        notice.Visibility = notice.Text == "" ? Visibility.Collapsed : Visibility.Visible;
    }

    StackPanel EmptyState()
    {
        var description = isCompact ? "La chat aperta comparirà qui dopo la prima risposta."
            : IsContainer() ? "Una chat aperta qui può lavorare su tutti i progetti di questa cartella."
            : "Inizia la prima conversazione con Claude su questo progetto.";
        UIElement[] actions = isCompact ? [] : [Ui.Button("Nuova chat", () => { if (path is { } p) window.Dialogs.Run(() => window.Launch(p)); }, accent: true)];
        return Ui.Nothing(Ui.Icon(Icons.Chat, 32), "Ancora nessuna chat", description, actions);
    }

    bool IsContainer() => path is { } project && store.Rows.List("projects").Concat(store.Rows.List("favorites"))
        .Any(r => Store.Same(r.Text("path"), project) && r.Flag("isContainer"));

    List<Entry> Entries(List<Saved> chats)
    {
        var result = new List<Entry>();
        foreach (var (title, items) in Groups(chats))
        {
            result.Add(new Entry(title, null, null, false, false, false));
            for (var i = 0; i < items.Count; i++)
            {
                var chat = items[i];
                var open = store.OpenChats.FirstOrDefault(c => c.Text("id") == chat.Id);
                var activity = open != null && open.Flag("isBusy") ? open.Text("status") == "waiting" ? "waiting" : "working" : null;
                var isCurrent = isCompact && store.VisibleChat?.Id == chat.Id;
                result.Add(new Entry(null, chat, activity, isCurrent, i == 0, i == items.Count - 1));
            }
        }
        return result;
    }

    void Fill(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        cell.Children.Clear();
        cell.ColumnDefinitions.Clear();
        cell.Padding = new Thickness(0);
        e.ItemContainer.ContextFlyout = null;
        if (e.InRecycleQueue || e.Item is not Entry entry) return;
        e.Handled = true;
        e.ItemContainer.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        e.ItemContainer.Margin = new Thickness(0);
        e.ItemContainer.Padding = new Thickness(0);
        e.ItemContainer.MinHeight = 0;

        if (entry.Heading is { } heading)
        {
            cell.Children.Add(Ui.Text(heading, 14, secondary: true, bold: true));
            cell.Padding = new Thickness(4, 14, 0, 6);
            return;
        }
        var chat = entry.Chat!;

        var texts = Ui.Column(2, Ui.Text(OneLine(chat.Title), 14, bold: true));
        if (chat.LastPrompt != "" && chat.LastPrompt != chat.Title) texts.Children.Add(Ui.Text(OneLine(chat.LastPrompt), 12, secondary: true));
        var parts = new List<FrameworkElement>();
        if (!isCompact) parts.Add(Bubble(entry.IsCurrent));
        var textIndex = parts.Count;
        parts.Add(texts);
        if (Ui.Activity(entry.Activity ?? "", 14) is { } mark) parts.Add(mark);
        parts.Add(Ui.Text(Time(chat.Date), 12, secondary: true));

        var row = Ui.Columns(parts.Select((_, i) => i == textIndex ? Ui.Rest : Ui.Fit).ToArray());
        row.ColumnSpacing = 12;
        for (var i = 0; i < parts.Count; i++) row.Children.Add(parts[i].At(0, i));
        row.Padding = new Thickness(12, isCompact ? 8 : 10, 12, isCompact ? 8 : 10);

        var body = Ui.Column(0, row);
        if (!entry.IsFirst)
        {
            var divider = new Border { Height = 1, Margin = new Thickness(isCompact ? 12 : 52, 0, 0, 0) };
            Ui.Themed(divider, "CardStrokeColorDefaultBrush", brush => divider.Background = brush);
            body.Children.Insert(0, divider);
        }
        var card = new Border
        {
            CornerRadius = new CornerRadius(entry.IsFirst ? 12 : 0, entry.IsFirst ? 12 : 0, entry.IsLast ? 12 : 0, entry.IsLast ? 12 : 0),
            BorderThickness = new Thickness(1, entry.IsFirst ? 1 : 0, 1, entry.IsLast ? 1 : 0),
            Child = body,
        };
        if (entry.IsCurrent) Ui.Themed(card, "AccentTextFillColorPrimaryBrush", brush => card.Background = Tinted(brush, 0.16));
        else Ui.Themed(card, "CardBackgroundFillColorDefaultBrush", brush => card.Background = brush);
        Ui.Themed(card, "CardStrokeColorDefaultBrush", brush => card.BorderBrush = brush);
        cell.Children.Add(card);

        var menu = new MenuFlyout();
        menu.Items.Add(Ui.Item("Apri chat", () => Open(chat), Icons.Chat));
        if (path is { } project) menu.Items.Add(ChatRename.Item(window, project, chat.Id, () => chat.Title));
        menu.Items.Add(Ui.Item("Copia ID sessione", () => Ui.Copy(chat.Id), Icons.Copy));
        e.ItemContainer.ContextFlyout = menu;
    }

    FrameworkElement Bubble(bool isCurrent)
    {
        var icon = Ui.Icon(Icons.Chat, 15);
        icon.HorizontalAlignment = HorizontalAlignment.Center;
        icon.VerticalAlignment = VerticalAlignment.Center;
        var bubble = new Border { Width = 28, Height = 28, CornerRadius = new CornerRadius(14), Child = icon };
        Ui.Themed(icon, "AccentTextFillColorPrimaryBrush", brush => icon.Foreground = brush);
        Ui.Themed(bubble, "AccentTextFillColorPrimaryBrush", brush => bubble.Background = Tinted(brush, 0.1));
        return bubble;
    }

    /// Opens the chat, and ignores a second click within the double click time.
    void Open(Saved chat)
    {
        if (DateTime.Now - lastOpen < TimeSpan.FromMilliseconds(GetDoubleClickTime())) return;
        lastOpen = DateTime.Now;
        if (path is { } project) window.Dialogs.Run(() => window.Launch(project, chat.Id, chat.Title));
        onOpen?.Invoke();
    }

    static List<(string Title, List<Saved> Items)> Groups(List<Saved> chats)
    {
        var keys = new List<string>();
        var groups = new Dictionary<string, List<Saved>>();
        var today = DateTime.Today;
        foreach (var chat in chats)
        {
            var date = Local(chat.Date).Date;
            var days = (today - date).Days;
            var key = days == 0 ? "Oggi" : days == 1 ? "Ieri" : days < 7 ? "Ultimi 7 giorni" : days < 30 ? "Ultimi 30 giorni"
                : Capitalised(date.ToString("MMMM yyyy", CultureInfo.CurrentCulture));
            if (!groups.TryGetValue(key, out var items))
            {
                items = [];
                groups[key] = items;
                keys.Add(key);
            }
            items.Add(chat);
        }
        return keys.Select(k => (k, groups[k])).ToList();
    }

    static string Time(double milliseconds)
    {
        var date = Local(milliseconds);
        return date.Date == DateTime.Today ? date.ToString("HH:mm", CultureInfo.CurrentCulture) : date.ToString("d MMM", CultureInfo.CurrentCulture);
    }

    static DateTime Local(double milliseconds) => DateTimeOffset.FromUnixTimeMilliseconds((long)milliseconds).LocalDateTime;

    static string Capitalised(string text) => text.Length == 0 ? text : char.ToUpper(text[0], CultureInfo.CurrentCulture) + text[1..];

    static string OneLine(string text)
    {
        var line = string.Join(' ', text.Split((char[]?)null, 60, StringSplitOptions.RemoveEmptyEntries));
        return line.Length > 300 ? line[..300] : line;
    }

    static Brush Tinted(Brush brush, double opacity) => brush is SolidColorBrush solid ? new SolidColorBrush(solid.Color) { Opacity = opacity } : brush;

    [DllImport("user32.dll")] static extern uint GetDoubleClickTime();
}
