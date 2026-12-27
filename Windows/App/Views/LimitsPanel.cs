using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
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

    /// The text colour of the theme with a given alpha: the Mac's "primary.opacity" and "quaternary" shades.
    public static Brush Ink(byte alpha) => Theme("TextFillColorPrimaryBrush") is SolidColorBrush s
        ? new SolidColorBrush(Color.FromArgb(alpha, s.Color.R, s.Color.G, s.Color.B))
        : Ui.Tint(alpha);
}

/// The refresh button, 18 points as on the Mac; a ring takes its place while a reading runs.
sealed class RefreshControl : Grid
{
    readonly MainWindow window;
    readonly Button button;
    readonly ProgressRing ring = new() { Width = 12, Height = 12, Visibility = Visibility.Collapsed, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    readonly TextBlock soonText = Ui.Text("", 12, wrap: true);
    readonly Flyout soon = new();

    public RefreshControl(MainWindow window)
    {
        this.window = window;
        Width = 18;
        Height = 18;
        soonText.Margin = new Thickness(4);
        soon.Content = soonText;
        button = new Button
        {
            Content = Ui.Icon(Icons.Refresh, 11), Width = 18, Height = 18, MinWidth = 0, MinHeight = 0, Padding = new Thickness(0),
            Background = new SolidColorBrush(Colors.Transparent), BorderThickness = new Thickness(0),
        };
        Ui.Themed(button, "TextFillColorSecondaryBrush", brush => button.Foreground = brush);
        ToolTipService.SetToolTip(button, "Aggiorna i limiti");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, "Aggiorna i limiti");
        button.Click += (_, _) => window.Dialogs.Run(Read);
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

/// The dot of the chats at work: it pulses like the Mac's, unless Windows asks for no animation.
sealed class WorkingDot
{
    public Ellipse Shape { get; } = new() { Width = 6, Height = 6 };
    readonly Storyboard pulse = new();
    bool wanted, pulsing;

    public WorkingDot()
    {
        var fade = new DoubleAnimation
        {
            From = 1, To = 0.25, Duration = new Duration(TimeSpan.FromSeconds(0.8)), AutoReverse = true,
            RepeatBehavior = new RepeatBehavior { Type = RepeatBehaviorType.Forever },
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseInOut },
        };
        Storyboard.SetTarget(fade, Shape);
        Storyboard.SetTargetProperty(fade, "Opacity");
        pulse.Children.Add(fade);
        // A storyboard can only start once the dot is in the tree.
        Shape.Loaded += (_, _) => Apply();
    }

    public void Set(bool busy, bool isDark)
    {
        Shape.Fill = LimitColors.Risk("tight", isDark);
        wanted = busy && new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
        Apply();
    }

    void Apply()
    {
        if (!Shape.IsLoaded || wanted == pulsing) return;
        pulsing = wanted;
        if (wanted) pulse.Begin();
        else
        {
            pulse.Stop();
            Shape.Opacity = 1;
        }
    }
}

/// The limit that matters most, in the sidebar. A click opens the detail; the refresh button does not.
sealed partial class LimitsPanel : Grid
{
    readonly MainWindow window;
    readonly FrameworkElement logo = Ui.Claude(12);
    readonly TextBlock name = Ui.Text("Limiti", 12);
    readonly TextBlock percent = LimitDraw.Mono("–", 13);
    readonly TextBlock words = Ui.Text("", 12);
    readonly TextBlock burst = Ui.Text("", 11);
    readonly TextBlock count = Ui.Text("", 12);
    readonly WorkingDot dot = new();
    readonly StackPanel working;
    readonly Canvas track = new() { Height = 9 };
    readonly Rectangle trackBar = new() { Height = 4, RadiusX = 2, RadiusY = 2 };
    readonly Rectangle usedBar = new() { Height = 4, RadiusX = 2, RadiusY = 2 };
    readonly Rectangle tick = new() { Width = 2, Height = 9 };
    readonly Rectangle hover = new() { RadiusX = 8, RadiusY = 8, Visibility = Visibility.Collapsed, IsHitTestVisible = false };
    readonly RefreshControl refresh;
    readonly Grid footer;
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
        working = Ui.Row(5, dot.Shape, count);
        var top = Ui.Columns(Ui.Rest, Ui.Fit);
        top.Children.Add(Ui.Row(5, logo, name).At(0, 0));
        top.Children.Add(percent.At(0, 1));

        track.Children.Add(trackBar);
        track.Children.Add(usedBar);
        track.Children.Add(tick);
        Canvas.SetTop(trackBar, 2.5);
        Canvas.SetTop(usedBar, 2.5);
        track.SizeChanged += (_, _) => DrawTrack();

        burst.Margin = new Thickness(6, 0, 0, 0);
        working.Margin = new Thickness(6, 0, 0, 0);
        refresh.Margin = new Thickness(6, 0, 0, 0);
        footer = Ui.Columns(Ui.Rest, Ui.Fit, Ui.Fit, Ui.Fit);
        footer.Height = 18;
        footer.Children.Add(words);
        footer.Children.Add(burst.At(0, 1));
        footer.Children.Add(working.At(0, 2));
        footer.Children.Add(refresh.At(0, 3));

        var content = Ui.Column(5, Ui.Column(4, top, track), footer);
        content.Margin = new Thickness(8, 6, 8, 6);
        // The whole panel is a button, with the values above it: only the refresh button takes clicks of its own.
        foreach (var shown in new UIElement[] { top, track, words, burst, working, logo }) shown.IsHitTestVisible = false;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(open, "Dettaglio dei limiti");
        open.Click += (_, _) => window.Dialogs.Run(() => new LimitsDetail(window).Show());
        open.PointerEntered += (_, _) => { hover.Fill = LimitColors.Ink(16); hover.Visibility = Visibility.Visible; };
        open.PointerExited += (_, _) => hover.Visibility = Visibility.Collapsed;
        Children.Add(open);
        Children.Add(hover);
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
        var secondary = LimitColors.Theme("TextFillColorSecondaryBrush");
        var tertiary = LimitColors.Theme("TextFillColorTertiaryBrush");
        var primary = LimitColors.Theme("TextFillColorPrimaryBrush");
        var windows = limits.List("windows").ToList();
        var busy = store.OpenChats.Count(c => c.Text("status") == "working");
        count.Text = busy.ToString();
        count.Foreground = secondary;
        dot.Set(busy > 0, isDark);
        working.Visibility = busy > 0 ? Visibility.Visible : Visibility.Collapsed;
        refresh.SetUpdating(limits.Flag("isUpdating"));
        ToolTipService.SetToolTip(open, string.Join("\n", windows.Select(w => w.Text("spoken"))));
        trackBar.Fill = LimitColors.Ink(26);

        if (!limits.Flag("isAvailable"))
        {
            logo.Visibility = Visibility.Collapsed;
            name.Text = "Nessun limite di abbonamento";
            name.Foreground = secondary;
            percent.Text = "";
            words.Text = "";
            burst.Text = "";
            track.Visibility = Visibility.Collapsed;
            footer.Visibility = Visibility.Collapsed;
            return;
        }
        logo.Visibility = Visibility.Visible;
        track.Visibility = Visibility.Visible;
        footer.Visibility = Visibility.Visible;

        var index = limits["critical"] is JsonValue v && v.TryGetValue(out double position) ? (int)position : -1;
        var critical = index >= 0 && index < windows.Count ? windows[index] : null;
        var isOld = critical?.Flag("isOld") ?? false;
        var state = critical?.Text("state") ?? "";
        var dim = critical is null || isOld;

        name.Text = critical is null ? "Limiti" : critical.Text("name");
        name.Foreground = dim ? tertiary : secondary;
        percent.Text = critical is null ? "–" : critical.Text("percent");
        percent.Foreground = dim ? secondary : primary;
        words.Text = critical is null ? "in attesa di una lettura" : critical.Text("words");
        burst.Text = critical is null || isOld ? "" : critical.Text("burst");
        burst.Foreground = secondary;
        burst.Visibility = burst.Text == "" ? Visibility.Collapsed : Visibility.Visible;
        used = critical?.Number("used") ?? 0;
        even = critical?.Number("even") ?? 0;
        hasTick = critical is not null;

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

/// The limits in the title bar, shown while the sidebar is hidden: the limit that matters most. A click opens the same detail.
sealed partial class LimitsCompactButton : Button
{
    readonly MainWindow window;
    readonly FrameworkElement logo = Ui.Claude(12);
    readonly TextBlock percent = LimitDraw.Mono("–", 12);
    bool isWanted;
    /// Only while the sidebar, which has the whole panel, is hidden.
    public bool IsWanted { set { isWanted = value; Update(); } }

    public LimitsCompactButton(MainWindow window)
    {
        this.window = window;
        Background = new SolidColorBrush(Colors.Transparent);
        BorderThickness = new Thickness(0);
        Padding = new Thickness(4, 0, 4, 0);
        Content = Ui.Row(4, logo, percent);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(this, "Limiti");
        Click += (_, _) => window.Dialogs.Run(() => new LimitsDetail(window).Show());
        window.Store.LimitsChanged += Update;
        ActualThemeChanged += (_, _) => Update();
        Update();
    }

    void Update()
    {
        var limits = window.Store.Limits;
        if (!isWanted || limits.Count == 0 || !limits.Flag("isAvailable"))
        {
            Visibility = Visibility.Collapsed;
            return;
        }
        Visibility = Visibility.Visible;
        var windows = limits.List("windows").ToList();
        var index = limits["critical"] is JsonValue v && v.TryGetValue(out double position) ? (int)position : -1;
        var critical = index >= 0 && index < windows.Count ? windows[index] : null;
        var dim = critical is null || critical.Flag("isOld");
        percent.Text = critical is null ? "–" : critical.Text("percent");
        percent.Foreground = dim ? LimitColors.Theme("TextFillColorSecondaryBrush") : LimitColors.Risk(critical!.Text("state"), ActualTheme == ElementTheme.Dark);
        ToolTipService.SetToolTip(this, string.Join("\n", windows.Select(w => w.Text("spoken"))));
    }
}
