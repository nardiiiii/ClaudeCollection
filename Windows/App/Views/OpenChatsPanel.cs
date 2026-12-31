using System.Numerics;
using System.Text;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace ClaudeCollection.Views;

/// The chats open in the app, whatever their project: a strip of icons that expands upwards into a list.
sealed partial class OpenChatsPanel : Grid
{
    const double Slot = 28, MaxRows = 8;
    /// Margins and padding around the strip.
    const double Chrome = 28;

    readonly MainWindow window;
    readonly Store store;
    /// Controls of each open chat, kept while it stays open: a ring rebuilt at each event would restart.
    readonly Dictionary<string, Entry> entries = [];
    readonly StackPanel strip = new() { Orientation = Orientation.Horizontal };
    readonly StackPanel list = new();
    readonly ScrollViewer scroll;
    readonly Button toggle;
    readonly FontIcon more;
    readonly Microsoft.UI.Xaml.Shapes.Ellipse alert = new()
    {
        Width = 7, Height = 7, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
        Margin = new Thickness(0, 2, 2, 0), Visibility = Visibility.Collapsed,
    };
    bool isExpanded;
    int fitting = 1;

    public OpenChatsPanel(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        Margin = new Thickness(10, 0, 10, 8);
        Visibility = Visibility.Collapsed;

        more = Ui.Icon(Icons.More, 12);
        toggle = new Button
        {
            Content = new Grid { Children = { more, alert } }, Width = Slot, Height = Slot,
            Padding = new Thickness(0), MinWidth = 0, MinHeight = 0, BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        toggle.Click += (_, _) => { SetExpanded(!isExpanded); Refresh(); };

        scroll = new ScrollViewer
        {
            Content = list, MaxHeight = Slot * MaxRows, Visibility = Visibility.Collapsed,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        };
        SetExpanded(false);

        var bar = Ui.Columns(Ui.Fit, Ui.Rest, Ui.Fit);
        bar.Children.Add(strip.At(0, 0));
        bar.Children.Add(toggle.At(0, 2));
        var card = new Border { Padding = new Thickness(4), CornerRadius = new CornerRadius(10), Child = Ui.Column(4, scroll, bar) };
        Ui.Themed(card, "CardBackgroundFillColorDefaultBrush", brush => card.Background = brush);
        Children.Add(card);

        SizeChanged += (_, e) => { fitting = Fitting(e.NewSize.Width); Refresh(); };
        store.OpenChatsChanged += Refresh;
        store.SelectionChanged += Refresh;
        window.TabChanged += Refresh;
        Refresh();
    }

    /// The strip keeps room for the button; the list shows every chat.
    static int Fitting(double width) => Math.Max(1, (int)((width - Chrome) / Slot) - 1);

    internal static string TitleOf(JsonObject chat) => TitleOf(chat.Text("title"));

    internal static string TitleOf(string title) => title is { Length: > 0 } ? title : "Nuova chat";

    /// The state in words, as the Mac's tooltips say it.
    internal static string Words(string status) => status switch
    {
        "working" => "Al lavoro",
        "waiting" => "Claude aspetta una tua risposta",
        "failed" => "Si è fermata per un errore",
        "empty" => "Ancora nessun messaggio",
        _ => "Pronta",
    };

    void Refresh()
    {
        var chats = store.OpenChats;
        var ids = chats.Select(c => c.Text("id")).ToHashSet();
        foreach (var gone in entries.Keys.Where(id => !ids.Contains(id)).ToList()) Forget(gone);

        var current = window.ShowsChats ? store.VisibleChat?.Id : null;
        for (var i = 0; i < chats.Count; i++)
        {
            var id = chats[i].Text("id");
            if (!entries.TryGetValue(id, out var entry)) entries[id] = entry = new Entry(this, id);
            entry.Update(chats[i], id == current);
            Place(list, i, entry.Row);
            if (i < fitting) Place(strip, i, entry.Icon);
        }
        while (strip.Children.Count > Math.Min(chats.Count, fitting)) strip.Children.RemoveAt(strip.Children.Count - 1);

        // Chats left out of the strip can need the user too.
        var hidden = chats.Skip(fitting).Select(c => c.Text("status")).ToList();
        alert.Fill = hidden.Contains("failed") ? Ui.Red() : Ui.Orange();
        alert.Visibility = !isExpanded && hidden.Any(s => s is "waiting" or "failed") ? Visibility.Visible : Visibility.Collapsed;

        Visibility = chats.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        if (chats.Count == 0 && isExpanded) SetExpanded(false);
    }

    /// Moves an element only when it is out of place: a control that is moved again can lose its state.
    static void Place(Panel panel, int index, UIElement element)
    {
        if (index < panel.Children.Count && panel.Children[index] == element) return;
        panel.Children.Remove(element);
        panel.Children.Insert(index, element);
    }

    void Forget(string id)
    {
        if (!entries.Remove(id, out var entry)) return;
        list.Children.Remove(entry.Row);
        strip.Children.Remove(entry.Icon);
    }

    void SetExpanded(bool value)
    {
        isExpanded = value;
        scroll.Visibility = value ? Visibility.Visible : Visibility.Collapsed;
        var name = value ? "Nascondi l'elenco delle chat aperte" : "Mostra l'elenco delle chat aperte";
        ToolTipService.SetToolTip(toggle, name);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, name);
    }

    void Show(string id) => window.Dialogs.Run(() => store.ShowOpenChat(id));

    void Close(string id) => window.Dialogs.Run(() => CloseChat(window, id));

    void Rename(string id)
    {
        if (store.OpenChats.FirstOrDefault(c => c.Text("id") == id) is { } chat)
            window.Dialogs.Run(() => ChatRename.Ask(window, chat.Text("path"), id, chat.Text("title")));
    }

    /// A busy chat asks first; closing it stops Claude.
    internal static async Task CloseChat(MainWindow window, string id)
    {
        var chat = window.Store.OpenChats.FirstOrDefault(c => c.Text("id") == id);
        var busy = chat?.Flag("isBusy") ?? false;
        if (busy && chat is { } shown)
        {
            var title = TitleOf(shown);
            var message = shown.Text("status") == "waiting"
                ? $"In “{title}” Claude aspetta una tua risposta. La conversazione resta salvata."
                : $"“{title}” è ancora al lavoro. La conversazione resta salvata.";
            if (!await window.Dialogs.Confirm("Interrompere Claude e chiudere la chat?", message, "Interrompi e chiudi")) return;
        }
        await window.Store.Ask(id, "chat.close", new JsonObject { ["confirmed"] = busy });
    }

    static Color Hsb(double hue, double saturation, double brightness)
    {
        var h = hue * 6;
        var sector = (int)Math.Floor(h) % 6;
        var f = h - Math.Floor(h);
        var p = brightness * (1 - saturation);
        var q = brightness * (1 - saturation * f);
        var t = brightness * (1 - saturation * (1 - f));
        var (r, g, b) = sector switch
        {
            0 => (brightness, t, p), 1 => (q, brightness, p), 2 => (p, brightness, t),
            3 => (p, q, brightness), 4 => (t, p, brightness), _ => (brightness, p, q),
        };
        return Color.FromArgb(255, (byte)Math.Round(r * 255), (byte)Math.Round(g * 255), (byte)Math.Round(b * 255));
    }

    /// The Mac's avatar: a symmetric 5×5 pattern and a colour, both from the chat's id, so a chat always looks the same.
    internal static Border Avatar(string id)
    {
        // FNV-1a, as on the Mac: the string hash of .NET can change at each launch.
        var hash = 0xcbf29ce484222325UL;
        foreach (var b in Encoding.UTF8.GetBytes(id)) hash = (hash ^ b) * 0x100000001b3UL;
        var color = Hsb((double)((hash >> 32) % 360) / 360, 0.65, 0.8);

        // 15 bits: the left half and the middle column of the grid, mirrored; too few cells are inverted.
        var bits = hash & 0x7fff;
        if (BitOperations.PopCount(bits) < 5) bits ^= 0x7fff;
        var cells = new Canvas { Width = 15, Height = 15 };
        for (var i = 0; i < 15; i++)
        {
            if (((bits >> i) & 1) == 0) continue;
            var (row, column) = (i / 3, i % 3);
            foreach (var x in new HashSet<int> { column, 4 - column })
            {
                var cell = new Microsoft.UI.Xaml.Shapes.Rectangle { Width = 3, Height = 3, Fill = new SolidColorBrush(color) };
                Canvas.SetLeft(cell, x * 3);
                Canvas.SetTop(cell, row * 3);
                cells.Children.Add(cell);
            }
        }
        return new Border
        {
            Width = 20, Height = 20, Padding = new Thickness(2.5), CornerRadius = new CornerRadius(5),
            Background = new SolidColorBrush(Color.FromArgb(51, color.R, color.G, color.B)), Child = cells,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
        };
    }

    /// A ring while Claude works, a dot otherwise. The ring is kept between events, so it does not restart.
    sealed class StateMark : Grid
    {
        readonly ProgressRing ring;
        readonly Microsoft.UI.Xaml.Shapes.Ellipse dot = new();
        string shown = "";

        public StateMark(double size)
        {
            HorizontalAlignment = HorizontalAlignment.Center;
            VerticalAlignment = VerticalAlignment.Center;
            ring = new ProgressRing { Width = size, Height = size, MinWidth = size, MinHeight = size, Visibility = Visibility.Collapsed };
            dot.Width = size * 0.6;
            dot.Height = size * 0.6;
            Children.Add(ring);
            Children.Add(dot);
        }

        public void Show(string status)
        {
            if (status == shown) return;
            shown = status;
            var working = status == "working";
            ring.IsActive = working;
            ring.Visibility = working ? Visibility.Visible : Visibility.Collapsed;
            dot.Visibility = working ? Visibility.Collapsed : Visibility.Visible;
            dot.Fill = status switch { "waiting" => Ui.Orange(), "failed" => Ui.Red(), _ => Ui.Tint(140) };
        }
    }

    /// The state of a chat in the list, as on the Mac: a ring while Claude works, otherwise a symbol.
    internal sealed class RowStatus : Grid
    {
        readonly ProgressRing ring = new() { Width = 14, Height = 14, MinWidth = 14, MinHeight = 14, Visibility = Visibility.Collapsed };
        readonly FontIcon icon = new() { FontSize = 14 };
        /// The colour of the quiet states; taken again when the theme changes.
        Brush? quiet;
        string shown = "";

        public RowStatus()
        {
            Width = 18;
            Height = 18;
            HorizontalAlignment = HorizontalAlignment.Center;
            VerticalAlignment = VerticalAlignment.Center;
            Children.Add(ring);
            Children.Add(icon);
            Ui.Themed(icon, "TextFillColorTertiaryBrush", brush => { quiet = brush; Paint(); });
        }

        public void Show(string status)
        {
            if (status == shown) return;
            shown = status;
            var working = status == "working";
            ring.IsActive = working;
            ring.Visibility = working ? Visibility.Visible : Visibility.Collapsed;
            icon.Visibility = working ? Visibility.Collapsed : Visibility.Visible;
            icon.Glyph = status switch { "waiting" => Icons.Waiting, "failed" => Icons.Warning, "empty" => Icons.Empty, _ => Icons.CheckCircle };
            Paint();
        }

        void Paint() => icon.Foreground = shown switch { "waiting" => Ui.Orange(), "failed" => Ui.Red(), _ => quiet };
    }

    /// The controls of one open chat, in the strip and in the list.
    sealed class Entry
    {
        readonly OpenChatsPanel panel;
        readonly string id;
        readonly Border iconHighlight, rowHighlight;
        readonly TextBlock label = new() { FontSize = 14, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        readonly StateMark iconMark = new(10) { HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top };
        readonly RowStatus rowMark = new();
        readonly Microsoft.UI.Xaml.Documents.Run titleRun = new(), projectRun = new();
        string shownLine = "", shownTip = "";
        bool shownCurrent;

        public Button Icon { get; }
        public Button Row { get; }

        public Entry(OpenChatsPanel panel, string id)
        {
            this.panel = panel;
            this.id = id;

            var iconContent = new Grid { Width = Slot, Height = Slot };
            iconContent.Children.Add(Avatar(id));
            iconContent.Children.Add(iconMark);
            iconHighlight = new Border { CornerRadius = new CornerRadius(6), Width = Slot, Height = Slot, Child = iconContent };
            Icon = new Button
            {
                Content = iconHighlight, Width = Slot, Height = Slot, Padding = new Thickness(0), MinWidth = 0, MinHeight = 0,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderThickness = new Thickness(0), HorizontalContentAlignment = HorizontalAlignment.Stretch,
            };

            var rowContent = Ui.Columns(new GridLength(Slot), Ui.Rest, new GridLength(Slot));
            rowContent.Children.Add(Avatar(id).At(0, 0));
            rowContent.Children.Add(label.At(0, 1));
            rowContent.Children.Add(rowMark.At(0, 2));
            rowHighlight = new Border { CornerRadius = new CornerRadius(6), Height = Slot, Child = rowContent };
            Row = new Button
            {
                Content = rowHighlight, Height = Slot, Padding = new Thickness(0), MinHeight = 0,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), HorizontalAlignment = HorizontalAlignment.Stretch,
                BorderThickness = new Thickness(0), HorizontalContentAlignment = HorizontalAlignment.Stretch,
            };

            label.Inlines.Add(titleRun);
            label.Inlines.Add(projectRun);
            Ui.Themed(label, "TextFillColorSecondaryBrush", brush => projectRun.Foreground = brush);
            Icon.Click += (_, _) => panel.Show(id);
            Row.Click += (_, _) => panel.Show(id);
            Icon.ContextFlyout = Menu();
            Row.ContextFlyout = Menu();
        }

        MenuFlyout Menu()
        {
            var menu = new MenuFlyout();
            menu.Items.Add(Ui.Item("Rinomina chat…", () => panel.Rename(id), Icons.Rename));
            menu.Items.Add(Ui.Item("Chiudi chat", () => panel.Close(id), Icons.Close));
            return menu;
        }

        public void Update(JsonObject chat, bool isCurrent)
        {
            var title = TitleOf(chat);
            var project = Path.GetFileName(chat.Text("path").TrimEnd('\\', '/'));
            var line = $"{title} - {project}";
            if (line != shownLine)
            {
                shownLine = line;
                titleRun.Text = title;
                projectRun.Text = $" - {project}";
            }

            var status = chat.Text("status");
            var tip = $"{line}\n{Words(status)}";
            if (tip != shownTip)
            {
                shownTip = tip;
                ToolTipService.SetToolTip(Icon, project);
                ToolTipService.SetToolTip(Row, tip);
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(Icon, tip);
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(Row, tip);
            }
            iconMark.Show(status);
            // The strip marks only the chats that need the user, as on the Mac.
            iconMark.Visibility = status is "waiting" or "failed" ? Visibility.Visible : Visibility.Collapsed;
            rowMark.Show(status);

            if (isCurrent != shownCurrent)
            {
                shownCurrent = isCurrent;
                var highlight = isCurrent ? Ui.Tint(40) : null;
                iconHighlight.Background = highlight;
                rowHighlight.Background = highlight;
            }
        }
    }
}
