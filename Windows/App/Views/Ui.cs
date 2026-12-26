using System.Diagnostics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;

namespace ClaudeCollection.Views;

/// Characters of Segoe Fluent Icons, the icon font of Windows 11.
static class Icons
{
    public const string Add = "\uE710", Folder = "\uE8B7", Refresh = "\uE72C", Settings = "\uE713", Star = "\uE734", StarFilled = "\uE735";
    public const string Send = "\uE724", Attach = "\uE723", Right = "\uE76C", Down = "\uE70D", Back = "\uE72B", Close = "\uE8BB", Stop = "\uE71A";
    public const string More = "\uE712", Filter = "\uE71C", Chat = "\uE8BD", NewFolder = "\uE8F4", Copy = "\uE8C8";
    public const string Edit = "\uE70F", Remove = "\uE738", Rename = "\uE8AC", Warning = "\uE7BA", Lock = "\uE72E", Package = "\uE7B8", Cloud = "\uE753", Tag = "\uE8EC", Terminal = "\uE756";
    public const string File = "\uE8A5", Import = "\uE8B5", Delete = "\uE74D", Show = "\uE890", Hide = "\uED1A", Paste = "\uE77F", Open = "\uE8A7";
}

/// Short ways to build controls: there are no XAML files.
static class Ui
{
    public static TextBlock Text(string text, double size = 14, bool secondary = false, bool bold = false, bool wrap = false) => new()
    {
        Text = text, FontSize = size, Opacity = secondary ? 0.65 : 1,
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
        TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
        VerticalAlignment = VerticalAlignment.Center,
    };

    public static FontIcon Icon(string glyph, double size = 14) => new() { Glyph = glyph, FontSize = size };

    public static StackPanel Column(double spacing, params UIElement[] children) => Fill(new StackPanel { Spacing = spacing }, children);
    public static StackPanel Row(double spacing, params UIElement[] children) => Fill(new StackPanel { Spacing = spacing, Orientation = Orientation.Horizontal }, children);

    static StackPanel Fill(StackPanel panel, UIElement[] children)
    {
        foreach (var child in children) panel.Children.Add(child);
        return panel;
    }

    public static Button Button(string text, Action click, bool accent = false)
    {
        var button = new Button { Content = text };
        if (accent) button.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        button.Click += (_, _) => click();
        return button;
    }

    /// A button with only an icon: its name shows on hover.
    public static Button IconButton(string glyph, string name, Action? click = null, double size = 14)
    {
        var button = new Button
        {
            Content = Icon(glyph, size), Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
            Padding = new Thickness(8), MinWidth = 32, MinHeight = 32,
        };
        ToolTipService.SetToolTip(button, name);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, name);
        if (click != null) button.Click += (_, _) => click();
        return button;
    }

    public static MenuFlyoutItem Item(string text, Action click, string? glyph = null, bool enabled = true)
    {
        var item = new MenuFlyoutItem { Text = text, IsEnabled = enabled };
        if (glyph != null) item.Icon = Icon(glyph);
        item.Click += (_, _) => click();
        return item;
    }

    /// Readable on light and dark backgrounds alike.
    public static SolidColorBrush Tint(byte alpha = 20) => new(Color.FromArgb(alpha, 128, 128, 128));
    public static SolidColorBrush Orange(byte alpha = 255) => new(Color.FromArgb(alpha, 224, 122, 32));
    public static SolidColorBrush Red(byte alpha = 255) => new(Color.FromArgb(alpha, 214, 69, 65));
    public static SolidColorBrush Green(byte alpha = 255) => new(Color.FromArgb(alpha, 46, 160, 67));

    /// Colours taken by name stay those of the theme of that moment: they are taken again when it changes.
    public static void Themed(FrameworkElement element, string key, Action<Brush> apply)
    {
        void Apply() => apply((Brush)Application.Current.Resources[key]);
        Apply();
        element.ActualThemeChanged += (_, _) => Apply();
    }

    public static T At<T>(this T element, int row = 0, int column = 0) where T : FrameworkElement
    {
        Grid.SetRow(element, row);
        Grid.SetColumn(element, column);
        return element;
    }

    public static Grid Rows(params GridLength[] heights)
    {
        var grid = new Grid();
        foreach (var height in heights) grid.RowDefinitions.Add(new RowDefinition { Height = height });
        return grid;
    }

    public static Grid Columns(params GridLength[] widths)
    {
        var grid = new Grid();
        foreach (var width in widths) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        return grid;
    }

    public static readonly GridLength Fit = GridLength.Auto;
    public static readonly GridLength Rest = new(1, GridUnitType.Star);

    public static string Date(double milliseconds)
    {
        var date = DateTimeOffset.FromUnixTimeMilliseconds((long)milliseconds).LocalDateTime;
        var days = (DateTime.Today - date.Date).Days;
        return days == 0 ? $"oggi, {date:t}" : days == 1 ? $"ieri, {date:t}" : date.Year == DateTime.Today.Year ? date.ToString("d MMMM") : date.ToString("d MMMM yyyy");
    }

    public static string Accent(Windows.UI.ViewManagement.UISettings system, ElementTheme theme)
    {
        var color = system.GetColorValue(theme == ElementTheme.Dark ? Windows.UI.ViewManagement.UIColorType.AccentLight2 : Windows.UI.ViewManagement.UIColorType.AccentDark1);
        return $"#{color.R:x2}{color.G:x2}{color.B:x2}";
    }

    public static void Copy(string text)
    {
        var package = new DataPackage();
        package.SetText(text);
        Clipboard.SetContent(package);
    }

    /// Only shows it: a file named in a chat is never opened, because it could be a program.
    public static void Reveal(string path)
    {
        // Explorer has its own syntax, with the quotes in the middle. A path cannot hold quotes.
        if (path.Contains('"') || !(File.Exists(path) || Directory.Exists(path))) return;
        Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = false });
    }

    public static async Task OpenLink(string url)
    {
        if (Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Scheme is "https" or "http" or "mailto") await Windows.System.Launcher.LaunchUriAsync(uri!);
    }
}
