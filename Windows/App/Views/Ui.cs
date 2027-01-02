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
    public const string Add = "\uE710", Folder = "\uE8B7", Refresh = "\uE72C", Settings = "\uE713", Gauge = "\uEC4A", Star = "\uE734", StarFilled = "\uE735";
    public const string Send = "\uE724", Attach = "\uE723", Right = "\uE76C", Down = "\uE70D", Back = "\uE72B", Close = "\uE8BB", Stop = "\uE71A";
    public const string More = "\uE712", Filter = "\uE71C", Chat = "\uE8BD", NewFolder = "\uE8F4", Copy = "\uE8C8";
    public const string Edit = "\uE70F", Remove = "\uE738", Rename = "\uE8AC", History = "\uE81C", Download = "\uE896", StatusDot = "\uEA81", Warning = "\uE7BA", Lock = "\uE72E", Package = "\uE7B8", Cloud = "\uE753", Tag = "\uE8EC", Terminal = "\uE756";
    public const string FolderFilled = "\uE8D5", Container = "\uF0E2", Check = "\uE73E", Info = "\uE946", Code = "\uE943", List = "\uE8FD", Forward = "\uE7A6", Panel = "\uE8A0", ClosePanel = "\uE89F";
    public const string Waiting = "\uF716", Search = "\uE721", Globe = "\uE774", People = "\uE716", Help = "\uE897", Puzzle = "\uEA86", Bolt = "\uE945", Checklist = "\uE9D5", Clipboard = "\uF0E3";
    public const string Permissions = "\uE8D7", Sparkle = "\uEAB7", Page = "\uE7C3", Up = "\uE74A", ErrorCircle = "\uEA39", CheckCircle = "\uE930", Empty = "\uEA3A", Blocked = "\uE733", ToBottom = "\uE74B";

    /// The engine names symbols as the Mac does: the closest character of the font of Windows.
    public static string For(string symbol) => symbol switch
    {
        "terminal" => Terminal, "doc.text" or "doc.richtext" => File, "square.and.pencil" => Edit, "magnifyingglass" => Search, "globe" => Globe, "person.2" => People,
        "questionmark.bubble" => Help, "list.bullet" => List, "sparkles" => Sparkle, "checklist" => Checklist, "paperclip" => Attach, "paperplane" => Send, "macwindow" => Page,
        "puzzlepiece.extension" => Puzzle, "hand.raised" => Permissions, "hand.raised.slash" => Blocked, "bolt" => Bolt, "list.bullet.clipboard" => Clipboard, "exclamationmark.triangle" => Warning,
        _ => Settings,
    };
    public const string File = "\uE8A5", Delete = "\uE74D", Show = "\uE890", Paste = "\uE77F", Open = "\uE8A7", Keyboard = "\uE765", Undo = "\uE7A7";

    /// The icons of the menus of the Git view, by the SF Symbol the engine names; none for any other.
    public static string? ForMenu(string symbol) => symbol switch
    {
        "globe" => Globe, "doc.on.doc" => Copy, "tag" => Tag, "trash" => Delete, "pencil" => Edit, "plus" => Add, "cloud" => Cloud,
        "arrow.up" => Up, "arrow.down" or "arrow.down.to.line" => ToBottom, "arrow.uturn.backward" or "arrow.uturn.left" or "arrow.counterclockwise" => Undo,
        "checklist" => Checklist, "person" or "person.2" => People, "info.circle" => Info, "xmark.circle" => Close, "archivebox" => Package,
        "doc.text" => File, "checkmark.circle" => CheckCircle, "circle" => Empty, "line.3.horizontal.decrease" => Filter, "play" or "forward" => Right,
        _ => null,
    };
}

/// Short ways to build controls: there are no XAML files.
static class Ui
{
    /// Brings the rows of a list to `wanted`, touching only the stretch that differs: the rows before and after it stay as they are,
    /// with their selection and focus. Its list must have no `ItemContainerTransitions`: Windows would fade and slide every touched row.
    public static void Update<T>(System.Collections.ObjectModel.ObservableCollection<T> rows, List<T> wanted)
    {
        var same = EqualityComparer<T>.Default;
        var shorter = Math.Min(rows.Count, wanted.Count);
        int start = 0, tail = 0;
        while (start < shorter && same.Equals(rows[start], wanted[start])) start++;
        while (tail < shorter - start && same.Equals(rows[rows.Count - 1 - tail], wanted[wanted.Count - 1 - tail])) tail++;
        for (var i = start; i < wanted.Count - tail; i++)
        {
            if (i >= rows.Count - tail) rows.Insert(i, wanted[i]);
            else if (!same.Equals(rows[i], wanted[i])) rows[i] = wanted[i];
        }
        while (rows.Count > wanted.Count) rows.RemoveAt(rows.Count - tail - 1);
    }

    public static TextBlock Text(string text, double size = 14, bool secondary = false, bool bold = false, bool wrap = false) => new()
    {
        Text = text, FontSize = size, Opacity = secondary ? 0.65 : 1,
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
        TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
        VerticalAlignment = VerticalAlignment.Center,
    };

    public static FontIcon Icon(string glyph, double size = 14) => new() { Glyph = glyph, FontSize = size };

    const string ClaudeLogo = "m 4.7144 15.9555 4.7174 -2.6471 .079 -.2307 -.079 -.1275 h -.2307 l -.7893 -.0486 -2.6956 -.0729 -2.3375 -.0971 -2.2646 -.1214 -.5707 -.1215 -.5343 -.7042 .0546 -.3522 .4797 -.3218 .686 .0608 1.5179 .1032 2.2767 .1578 1.6514 .0972 2.4468 .255 h .3886 l .0546 -.1579 -.1336 -.0971 -.1032 -.0972 L 6.973 9.8356 l -2.55 -1.6879 -1.3356 -.9714 -.7225 -.4918 -.3643 -.4614 -.1578 -1.0078 .6557 -.7225 .8803 .0607 .2246 .0607 .8925 .686 1.9064 1.4754 2.4893 1.8336 .3643 .3035 .1457 -.1032 .0182 -.0728 -.164 -.2733 -1.3539 -2.4467 -1.445 -2.4893 -.6435 -1.032 -.17 -.6194 c -.0607 -.255 -.1032 -.4674 -.1032 -.7285 L 6.287 .1335 6.6997 0 l .9957 .1336 .419 .3642 .6192 1.4147 1.0018 2.2282 1.5543 3.0296 .4553 .8985 .2429 .8318 .091 .255 h .1579 v -.1457 l .1275 -1.706 .2368 -2.0947 .2307 -2.6957 .0789 -.7589 .3764 -.9107 .7468 -.4918 .5828 .2793 .4797 .686 -.0668 .4433 -.2853 1.8517 -.5586 2.9021 -.3643 1.9429 h .2125 l .2429 -.2429 .9835 -1.3053 1.6514 -2.0643 .7286 -.8196 .85 -.9046 .5464 -.4311 h 1.0321 l .759 1.1293 -.34 1.1657 -1.0625 1.3478 -.8804 1.1414 -1.2628 1.7 -.7893 1.36 .0729 .1093 .1882 -.0183 2.8535 -.607 1.5421 -.2794 1.8396 -.3157 .8318 .3886 .091 .3946 -.3278 .8075 -1.967 .4857 -2.3072 .4614 -3.4364 .8136 -.0425 .0304 .0486 .0607 1.5482 .1457 .6618 .0364 h 1.621 l 3.0175 .2247 .7892 .522 .4736 .6376 -.079 .4857 -1.2142 .6193 -1.6393 -.3886 -3.825 -.9107 -1.3113 -.3279 h -.1822 v .1093 l 1.0929 1.0686 2.0035 1.8092 2.5075 2.3314 .1275 .5768 -.3218 .4554 -.34 -.0486 -2.2039 -1.6575 -.85 -.7468 -1.9246 -1.621 h -.1275 v .17 l .4432 .6496 2.3436 3.5214 .1214 1.0807 -.17 .3521 -.6071 .2125 -.6679 -.1214 -1.3721 -1.9246 L 14.38 17.959 l -1.1414 -1.9428 -.1397 .079 -.674 7.2552 -.3156 .3703 -.7286 .2793 -.6071 -.4614 -.3218 -.7468 .3218 -1.4753 .3886 -1.9246 .3157 -1.53 .2853 -1.9004 .17 -.6314 -.0121 -.0425 -.1397 .0182 -1.4328 1.9672 -2.1796 2.9446 -1.7243 1.8456 -.4128 .164 -.7164 -.3704 .0667 -.6618 .4008 -.5889 2.386 -3.0357 1.4389 -1.882 .929 -1.0868 -.0062 -.1579 h -.0546 l -6.3385 4.1164 -1.1293 .1457 -.4857 -.4554 .0608 -.7467 .2307 -.2429 1.9064 -1.3114 Z";
    /// From Octicons by GitHub, MIT licence: the font of Windows has no branch.
    const string BranchShape = "M 9.5 3.25 a 2.25 2.25 0 1 1 3 2.122 V 6 A 2.5 2.5 0 0 1 10 8.5 H 6 a 1 1 0 0 0 -1 1 v 1.128 a 2.251 2.251 0 1 1 -1.5 0 V 5.372 a 2.25 2.25 0 1 1 1.5 0 v 1.836 A 2.493 2.493 0 0 1 6 7 h 4 a 1 1 0 0 0 1 -1 v -.628 A 2.25 2.25 0 0 1 9.5 3.25 Z m -6 0 a .75 .75 0 1 0 1.5 0 .75 .75 0 0 0 -1.5 0 Z m 8.25 -.75 a .75 .75 0 1 0 0 1.5 .75 .75 0 0 0 0 -1.5 Z M 4.25 12 a .75 .75 0 1 0 0 1.5 .75 .75 0 0 0 0 -1.5 Z";

    /// The logo of Claude, in its colour unless `isPlain`: then it takes the colour of the text around it.
    public static FrameworkElement Claude(double size = 14, bool isPlain = false)
    {
        var icon = Shape(ClaudeLogo, size, 24);
        if (!isPlain)
        {
            void Colour() => icon.Foreground = new SolidColorBrush(icon.ActualTheme == ElementTheme.Dark ? Color.FromArgb(255, 0xDE, 0x7A, 0x57) : Color.FromArgb(255, 0xC8, 0x61, 0x3F));
            Colour();
            icon.Loaded += (_, _) => Colour();
            icon.ActualThemeChanged += (_, _) => Colour();
        }
        return new Viewbox { Width = size, Height = size, Child = icon };
    }

    public static FrameworkElement Branch(double size = 14) => new Viewbox { Width = size, Height = size, Child = Shape(BranchShape, size, 16) };

    /// `side`: the square the path was drawn in.
    static PathIcon Shape(string path, double size, double side) => new()
    {
        Data = (Geometry)Microsoft.UI.Xaml.Markup.XamlBindingHelper.ConvertValue(typeof(Geometry), path), Width = side, Height = side,
    };

    /// What a chat of a project is doing: "working", "waiting", or nothing for any other value.
    public static FrameworkElement? Activity(string activity, double size = 14)
    {
        FrameworkElement? mark = activity switch
        {
            "working" => new ProgressRing { Width = size, Height = size, MinWidth = size, MinHeight = size },
            "waiting" => new FontIcon { Glyph = Icons.Waiting, FontSize = size, Foreground = Orange() },
            _ => null,
        };
        if (mark == null) return null;
        var name = activity == "waiting" ? "Claude aspetta una tua risposta" : "Al lavoro";
        ToolTipService.SetToolTip(mark, name);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(mark, name);
        return mark;
    }

    /// An empty place, explained: icon, title, text and what can be done.
    public static StackPanel Nothing(FrameworkElement icon, string title, string? text = null, params UIElement[] actions)
    {
        icon.Opacity = 0.55;
        icon.HorizontalAlignment = HorizontalAlignment.Center;
        var panel = Column(10, icon, Centred(Text(title, 18, bold: true, wrap: true)));
        if (text != null) panel.Children.Add(Centred(Text(text, secondary: true, wrap: true)));
        if (actions.Length > 0)
        {
            var row = Row(8, actions);
            row.HorizontalAlignment = HorizontalAlignment.Center;
            panel.Children.Add(row);
        }
        panel.MaxWidth = 420;
        panel.Margin = new Thickness(20);
        panel.HorizontalAlignment = HorizontalAlignment.Center;
        panel.VerticalAlignment = VerticalAlignment.Center;
        return panel;
    }

    static TextBlock Centred(TextBlock text) { text.TextAlignment = TextAlignment.Center; return text; }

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

    /// The keys in a tooltip follow the choices of the user.
    public static T Hinted<T>(T element, Model.Keys keys, string name, string id) where T : FrameworkElement
    {
        void Show() => ToolTipService.SetToolTip(element, keys.Hint(name, id));
        Show();
        keys.Changed += Show;
        return element;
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

    /// Under everything beside the sidebar. Solid, because a web page cannot let the backdrop of the window through: over a transparent one it is a grey rectangle.
    public const string Surface = "SolidBackgroundFillColorBaseBrush";

    /// A page that ends where the surface goes on, without a visible edge.
    public static void OnSurface(WebView2 page) => Themed(page, Surface, brush => { if (brush is SolidColorBrush solid) page.DefaultBackgroundColor = solid.Color; });

    /// No frame and no fill until the pointer is over it.
    public static T Subtle<T>(T button) where T : Button
    {
        foreach (var state in new[] { "", "PointerOver", "Pressed", "Disabled" })
        {
            button.Resources["ButtonBackground" + state] = state switch { "PointerOver" => Tint(40), "Pressed" => Tint(24), _ => Tint(0) };
            button.Resources["ButtonBorderBrush" + state] = Tint(0);
        }
        button.Background = Tint(0);
        button.BorderThickness = new Thickness(0);
        return button;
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

    /// "36 minuti fa", "ieri", "3 settimane fa": the words the Mac uses.
    public static string Relative(double milliseconds)
    {
        var date = DateTimeOffset.FromUnixTimeMilliseconds((long)milliseconds).LocalDateTime;
        var past = DateTime.Now - date;
        var days = (DateTime.Today - date.Date).Days;
        static string Ago(int count, string one, string many) => count == 1 ? $"1 {one} fa" : $"{count} {many} fa";
        if (past.TotalSeconds < 60) return past.TotalSeconds < 1 ? "ora" : Ago((int)past.TotalSeconds, "secondo", "secondi");
        if (past.TotalMinutes < 60) return Ago((int)past.TotalMinutes, "minuto", "minuti");
        if (past.TotalHours < 24 && days == 0) return Ago((int)past.TotalHours, "ora", "ore");
        if (days <= 1) return "ieri";
        if (days < 7) return Ago(days, "giorno", "giorni");
        var months = (DateTime.Today.Year - date.Year) * 12 + DateTime.Today.Month - date.Month - (DateTime.Today.Day < date.Day ? 1 : 0);
        if (months < 1) return days < 14 ? "la settimana scorsa" : Ago(days / 7, "settimana", "settimane");
        if (months < 12) return months == 1 ? "il mese scorso" : Ago(months, "mese", "mesi");
        return months < 24 ? "l'anno scorso" : Ago(months / 12, "anno", "anni");
    }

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
