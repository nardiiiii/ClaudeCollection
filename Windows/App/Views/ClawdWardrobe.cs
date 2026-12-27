using System.IO;
using System.Text;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace ClaudeCollection.Views;

/// The wardrobe of Clawd and of his five mini helpers. What there is to wear is known only by the page: this shows what `ask` answers and sends back the choices.
sealed class ClawdWardrobe(MainWindow window, Func<JsonObject, Task<JsonObject?>> ask)
{
    static readonly (string Id, string Name)[] Tabs = [("crews", "Squadre"), ("sets", "Completi"), ("hat", "Cappelli"), ("clothes", "Vestiti"), ("accessory", "Accessori"), ("favourites", "Preferiti")];
    static readonly string[] Parts = ["everyone", "him", "minis"];

    string tab = "crews", part = "everyone";
    int who, refreshes;
    bool rendered, setting;
    string? shownTab;
    readonly Dictionary<string, Task<ImageSource>> pictures = [];

    readonly StackPanel people = new() { Orientation = Orientation.Horizontal, Spacing = 12, HorizontalAlignment = HorizontalAlignment.Center };
    readonly StackPanel wearing = new() { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center };
    readonly StackPanel actions = new() { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
    readonly SelectorBar selector = new();
    readonly RadioButtons choice = new() { MaxColumns = 3, ItemsSource = new List<string> { "Tutti", "Solo Clawd", "Solo i mini" } };
    readonly VariableSizedWrapGrid cards = new() { Orientation = Orientation.Horizontal };
    readonly TextBlock empty = Ui.Text("Nessun preferito: vesti Clawd come vuoi, poi premi \"Salva questo look\".", 14, secondary: true, wrap: true);
    readonly Grid cardsHost = new();
    readonly ScrollViewer scroll = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    Grid? root;

    /// Opens the wardrobe with what Clawd wears now. Nothing opens if the answer is not available.
    public async Task Show()
    {
        root = Layout();
        await Refresh();
        if (!rendered) return;
        var dialog = new ContentDialog { Title = "Guardaroba di Clawd", CloseButtonText = "Fine", Content = root };
        dialog.Resources["ContentDialogMaxWidth"] = 720.0;
        await window.Dialogs.Show(dialog);
    }

    /// Builds the controls once; Render only changes what they show.
    Grid Layout()
    {
        foreach (var (id, name) in Tabs) selector.Items.Add(new SelectorBarItem { Text = name, Tag = id });
        selector.SelectionChanged += (_, _) =>
        {
            if (!setting && selector.SelectedItem?.Tag is string tabId && tabId != tab)
            {
                tab = tabId;
                window.Dialogs.Run(Refresh);
            }
        };
        choice.SelectionChanged += (_, _) =>
        {
            if (!setting && choice.SelectedIndex >= 0 && Parts[choice.SelectedIndex] != part)
            {
                part = Parts[choice.SelectedIndex];
                window.Dialogs.Run(Refresh);
            }
        };

        var grid = Ui.Rows(Ui.Fit, Ui.Fit, Ui.Fit, Ui.Fit, Ui.Fit, Ui.Rest);
        var room = window.Content.XamlRoot?.Size ?? new Windows.Foundation.Size(900, 740);
        grid.Width = Math.Clamp(room.Width - 120, 480, 600);
        grid.Height = Math.Clamp(room.Height - 220, 240, 520);
        wearing.Margin = new Thickness(0, 8, 0, 0);
        selector.Margin = new Thickness(0, 12, 0, 0);
        choice.Margin = new Thickness(0, 8, 0, 0);
        scroll.Margin = new Thickness(0, 8, 0, 0);
        scroll.Content = cardsHost;
        empty.TextAlignment = TextAlignment.Center;
        empty.MaxWidth = 420;
        empty.Margin = new Thickness(20, 40, 20, 0);
        empty.HorizontalAlignment = HorizontalAlignment.Center;
        empty.VerticalAlignment = VerticalAlignment.Top;
        cardsHost.Children.Add(cards);
        cardsHost.Children.Add(empty);
        grid.Children.Add(people.At(0));
        grid.Children.Add(wearing.At(1));
        grid.Children.Add(actions.At(2));
        grid.Children.Add(selector.At(3));
        grid.Children.Add(choice.At(4));
        grid.Children.Add(scroll.At(5));
        return grid;
    }

    /// Saves a choice, then shows the result.
    async Task Change(Action save)
    {
        save();
        await window.Store.Changed();
        await Refresh();
    }

    /// Asks what to show. An answer to a request that a newer one has replaced is dropped.
    async Task Refresh()
    {
        var request = ++refreshes;
        var shown = await ask(new JsonObject
        {
            ["outfit"] = window.Store.Preferences.ClawdOutfit,
            ["favourites"] = window.Store.Preferences.ClawdFavorites,
            ["tab"] = tab,
            ["who"] = who,
            ["part"] = part,
        });
        if (shown != null && request == refreshes) Render(shown);
    }

    void Render(JsonObject shown)
    {
        var list = shown.List("people").ToList();
        if (list.Count == 0) return;
        rendered = true;
        who = Math.Min(who, list.Count - 1);
        var forAll = shown.Flag("isForAll");
        var cardList = shown.List("cards").ToList();

        RenderPeople(list);

        var me = list[who];
        var title = me.Text("title");
        var wears = me.Text("wears");
        var worn = Ui.Text(wears == "" ? "niente addosso" : wears, 14, secondary: true);
        worn.MaxWidth = 460;
        wearing.Children.Clear();
        wearing.Children.Add(Ui.Text(title, 14, bold: true));
        wearing.Children.Add(worn);

        actions.Children.Clear();
        var anyone = shown.Flag("isAnyoneDressed");
        actions.Visibility = anyone ? Visibility.Visible : Visibility.Collapsed;
        if (anyone)
        {
            var toggled = shown.Text("toggled");
            var undressed = shown.Text("undressed");
            var nobody = shown.Text("nobody");
            actions.Children.Add(Ui.Button(shown.Flag("isSaved") ? "Togli dai preferiti" : "Salva questo look",
                () => window.Dialogs.Run(() => Change(() => window.Store.Preferences.ClawdFavorites = toggled))));
            if (shown.Flag("isDressed"))
                actions.Children.Add(Ui.Button($"Spoglia {title}", () => window.Dialogs.Run(() => Change(() => window.Store.Preferences.ClawdOutfit = undressed))));
            actions.Children.Add(Ui.Button("Spoglia tutti", () => window.Dialogs.Run(() => Change(() => window.Store.Preferences.ClawdOutfit = nobody))));
        }

        // Setting the selection from code must not ask again.
        setting = true;
        try
        {
            selector.SelectedItem = selector.Items.FirstOrDefault(item => (item.Tag as string) == tab);
            choice.SelectedIndex = Array.IndexOf(Parts, part);
        }
        finally { setting = false; }
        choice.Visibility = forAll && cardList.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

        var tabChanged = shownTab != tab;
        shownTab = tab;
        cards.ItemWidth = forAll ? 196 : 116;
        cards.MaximumRowsOrColumns = forAll ? 3 : 5;
        cards.Children.Clear();
        foreach (var card in cardList) cards.Children.Add(Card(card));
        empty.Visibility = tab == "favourites" && cardList.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        if (tabChanged) scroll.ChangeView(null, 0, null, true);
    }

    void RenderPeople(List<JsonObject> list)
    {
        people.Children.Clear();
        for (var i = 0; i < list.Count; i++)
        {
            var index = i;
            var title = list[i].Text("title");
            var wears = list[i].Text("wears");
            var label = wears == "" ? $"{title}: niente addosso" : $"{title}: {wears}";
            var bar = new Border { Height = 2, CornerRadius = new CornerRadius(1), Margin = new Thickness(0, 4, 0, 0), Background = Clear() };
            if (index == who) Ui.Themed(bar, "AccentFillColorDefaultBrush", brush => bar.Background = brush);
            var button = new Button
            {
                Background = Clear(), BorderThickness = new Thickness(0), Padding = new Thickness(4), VerticalAlignment = VerticalAlignment.Bottom,
                Content = Ui.Column(0, Picture(Obj(list[index], "picture")), bar),
            };
            ToolTipService.SetToolTip(button, label);
            AutomationProperties.SetName(button, label);
            button.Click += (_, _) =>
            {
                who = index;
                window.Dialogs.Run(Refresh);
            };
            people.Children.Add(button);
        }
    }

    FrameworkElement Card(JsonObject card)
    {
        var name = card.Text("name");
        var on = card.Flag("isOn");
        var outfit = card.Text("outfit");
        var label = Ui.Text(name, 12, wrap: true);
        label.TextAlignment = TextAlignment.Center;
        var button = new Button
        {
            Content = Ui.Column(6, Picture(Obj(card, "picture")), label),
            BorderThickness = new Thickness(2), BorderBrush = Clear(), CornerRadius = new CornerRadius(8), Margin = new Thickness(4), Padding = new Thickness(4),
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        if (on) Ui.Themed(button, "AccentFillColorDefaultBrush", brush => button.BorderBrush = brush);
        AutomationProperties.SetName(button, on ? $"{name}, in uso" : name);
        button.Click += (_, _) => window.Dialogs.Run(() => Change(() => window.Store.Preferences.ClawdOutfit = outfit));
        return button;
    }

    /// The picture at its own size; it fills in when its SVG has loaded, so the layout is not held up.
    Image Picture(JsonObject picture)
    {
        var width = picture.Number("width");
        var height = picture.Number("height");
        var image = new Image { Width = width, Height = height, Stretch = Stretch.Uniform, HorizontalAlignment = HorizontalAlignment.Center };
        var svg = picture.Text("source");
        if (!pictures.TryGetValue(svg, out var loading)) pictures[svg] = loading = LoadSvg(svg, width, height);
        Fill(image, loading);
        return image;
    }

    /// Rasterized at twice its size, to stay sharp on dense screens.
    static async Task<ImageSource> LoadSvg(string svg, double width, double height)
    {
        var source = new SvgImageSource { RasterizePixelWidth = width * 2, RasterizePixelHeight = height * 2 };
        using var stream = new MemoryStream(Encoding.UTF8.GetBytes(svg)).AsRandomAccessStream();
        var status = await source.SetSourceAsync(stream);
        if (status != SvgImageSourceLoadStatus.Success) throw new InvalidDataException($"SVG non caricato: {status}");
        return source;
    }

    /// Not started by a click, so a failure goes to the log instead of a dialog.
    static async void Fill(Image image, Task<ImageSource> source)
    {
        try { image.Source = await source; }
        catch (Exception e) { Log.Write(e); }
    }

    static JsonObject Obj(JsonObject parent, string name) => parent[name] as JsonObject ?? new JsonObject();

    static SolidColorBrush Clear() => new(Microsoft.UI.Colors.Transparent);
}
