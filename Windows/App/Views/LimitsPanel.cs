using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace ClaudeCollection.Views;

/// Colours of the limits, as on the Mac: light value first, dark value second.
static class LimitColors
{
    public static SolidColorBrush Hex(int light, int dark, bool isDark, byte alpha = 255)
    {
        var hex = isDark ? dark : light;
        return new SolidColorBrush(Color.FromArgb(alpha, (byte)(hex >> 16), (byte)(hex >> 8), (byte)hex));
    }

    public static SolidColorBrush Risk(string state, bool isDark, byte alpha = 255) => state switch
    {
        "tight" => Hex(0xA9780F, 0xE0C07D, isDark, alpha),
        "over" or "out" => Hex(0xC23B45, 0xE5808A, isDark, alpha),
        _ => Hex(0x5F8F3E, 0xA8C08F, isDark, alpha),
    };

    public static SolidColorBrush Claude(bool isDark, byte alpha = 255) => Hex(0xC8613F, 0xDE7A57, isDark, alpha);

    /// A theme brush of the app, with a grey fallback.
    public static Brush Theme(string key) => Application.Current.Resources.TryGetValue(key, out var value) && value is Brush brush ? brush : Ui.Tint(128);
}

/// The refresh button; a ring takes its place while a reading runs. Both stay, so the layout does not jump.
sealed class RefreshControl : Grid
{
    readonly MainWindow window;
    readonly Button button;
    readonly ProgressRing ring = new() { Width = 16, Height = 16, Visibility = Visibility.Collapsed };
    readonly TextBlock soonText = Ui.Text("", 12, wrap: true);
    readonly Flyout soon = new();

    public RefreshControl(MainWindow window, double size = 14)
    {
        this.window = window;
        soonText.Margin = new Thickness(4);
        soon.Content = soonText;
        button = Ui.IconButton(Icons.Refresh, "Aggiorna i limiti", () => window.Dialogs.Run(Read), size);
        Children.Add(button);
        Children.Add(ring);
    }

    /// Asks for a new reading; too soon, it says when the next one is possible.
    async Task Read()
    {
        var soonAt = (await window.Store.Engine.Ask("limits.read")).Text("availableAt");
        if (soonAt == "") return;
        soonText.Text = $"Potrai aggiornare di nuovo alle {soonAt}.";
        soon.ShowAt(button);
    }

    public void SetUpdating(bool isUpdating)
    {
        ring.IsActive = isUpdating;
        ring.Visibility = isUpdating ? Visibility.Visible : Visibility.Collapsed;
        button.Visibility = isUpdating ? Visibility.Collapsed : Visibility.Visible;
    }
}

/// The limit that matters most, in the sidebar. A click opens the detail; the refresh button does not.
sealed partial class LimitsPanel : Grid
{
    readonly MainWindow window;
    readonly TextBlock name = Ui.Text("Limiti", 12, secondary: true);
    readonly TextBlock percent = LimitDraw.Mono("–", 13);
    readonly TextBlock words = Ui.Text("", 12, secondary: true);
    readonly TextBlock burst = Ui.Text("", 11, secondary: true);
    readonly TextBlock count = Ui.Text("", 12, secondary: true);
    readonly Ellipse dot = new() { Width = 6, Height = 6 };
    readonly StackPanel working;
    readonly Canvas track = new() { Height = 9 };
    readonly Rectangle trackBar = new() { Height = 4, RadiusX = 2, RadiusY = 2 };
    readonly Rectangle usedBar = new() { Height = 4, RadiusX = 2, RadiusY = 2 };
    readonly Rectangle tick = new() { Width = 2, Height = 9 };
    readonly RefreshControl refresh;
    readonly Button open = new()
    {
        HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch,
        Background = new SolidColorBrush(Colors.Transparent), BorderThickness = new Thickness(0),
    };
    double used, even;
    bool hasTick;

    public LimitsPanel(MainWindow window)
    {
        this.window = window;
        refresh = new RefreshControl(window);
        working = Ui.Row(5, dot, count);
        var top = Ui.Columns(Ui.Rest, Ui.Fit);
        top.Children.Add(name);
        top.Children.Add(percent.At(0, 1));

        trackBar.Fill = Ui.Tint(40);
        track.Children.Add(trackBar);
        track.Children.Add(usedBar);
        track.Children.Add(tick);
        Canvas.SetTop(trackBar, 2.5);
        Canvas.SetTop(usedBar, 2.5);
        track.SizeChanged += (_, _) => DrawTrack();

        var footer = Ui.Columns(Ui.Rest, Ui.Fit, Ui.Fit, Ui.Fit);
        footer.Children.Add(words);
        footer.Children.Add(burst.At(0, 1));
        footer.Children.Add(working.At(0, 2));
        footer.Children.Add(refresh.At(0, 3));

        var content = Ui.Column(5, top, track, footer);
        content.Margin = new Thickness(8, 6, 8, 6);
        // The whole panel is a button, with the values above it: only the refresh button takes clicks of its own.
        foreach (var shown in new UIElement[] { top, track, words, burst, working }) shown.IsHitTestVisible = false;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(open, "Dettaglio dei limiti");
        open.Click += (_, _) => window.Dialogs.Run(() => new LimitsDetail(window).Show());
        Children.Add(open);
        Children.Add(content);

        window.Store.LimitsChanged += Update;
        window.Store.OpenChatsChanged += Update;
        ActualThemeChanged += (_, _) => Update();
        Update();
    }

    /// Only the values change: the controls stay, so that a button under the pointer keeps working.
    void Update()
    {
        var store = window.Store;
        var limits = store.Limits;
        Visibility = limits.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        if (limits.Count == 0) return;
        var isDark = ActualTheme == ElementTheme.Dark;
        var windows = limits.List("windows").ToList();
        var busy = store.OpenChats.Count(c => c.Text("status") == "working");
        count.Text = busy.ToString();
        dot.Fill = Ui.Orange();
        working.Visibility = busy > 0 ? Visibility.Visible : Visibility.Collapsed;
        refresh.SetUpdating(limits.Flag("isUpdating"));
        var lines = windows.Select(w => w.Text("spoken")).ToList();
        if (busy > 0) lines.Add(busy == 1 ? "Una chat al lavoro" : $"{busy} chat al lavoro");
        ToolTipService.SetToolTip(open, string.Join("\n", lines));

        if (!limits.Flag("isAvailable"))
        {
            name.Text = "Nessun limite di abbonamento";
            percent.Text = "";
            words.Text = "";
            burst.Text = "";
            track.Visibility = Visibility.Collapsed;
            return;
        }
        track.Visibility = Visibility.Visible;

        var index = limits["critical"] is JsonValue v && v.TryGetValue(out double position) ? (int)position : -1;
        var critical = index >= 0 && index < windows.Count ? windows[index] : null;
        var isOld = critical?.Flag("isOld") ?? false;
        var state = critical?.Text("state") ?? "";
        var secondary = LimitColors.Theme("TextFillColorSecondaryBrush");
        var primary = LimitColors.Theme("TextFillColorPrimaryBrush");
        var dim = critical is null || isOld;

        name.Text = critical is null ? "Limiti" : critical.Text("name");
        percent.Text = critical is null ? "–" : critical.Text("percent");
        words.Text = critical is null ? "in attesa di una lettura" : critical.Text("words");
        burst.Text = critical is null || isOld ? "" : critical.Text("burst");
        used = critical?.Number("used") ?? 0;
        even = critical?.Number("even") ?? 0;
        hasTick = critical is not null;

        percent.Foreground = isOld ? secondary : primary;
        usedBar.Fill = dim ? secondary : LimitColors.Risk(state, isDark);
        tick.Fill = dim ? secondary : primary;
        var calm = dim || state == "ok";
        words.Foreground = calm ? secondary : LimitColors.Risk(state, isDark);
        DrawTrack();
    }

    void DrawTrack()
    {
        var width = track.ActualWidth;
        trackBar.Width = width;
        usedBar.Width = width * Math.Clamp(used, 0, 100) / 100;
        tick.Visibility = hasTick ? Visibility.Visible : Visibility.Collapsed;
        Canvas.SetLeft(tick, width * Math.Clamp(even, 0, 100) / 100 - 1);
        Canvas.SetTop(tick, 0);
    }
}
