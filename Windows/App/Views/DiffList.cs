using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace ClaudeCollection.Views;

/// The lines of a change, as on the Mac: numbers, a sign and the text. Only those on screen are built, so a very long one opens at once. Ctrl+C copies the selected lines.
sealed partial class DiffList : Grid
{
    /// Longer lines are cut, as on the Mac.
    const int MaxLineLength = 2000;

    sealed class Line(string sign, string old, string now, string text, int start, JsonArray? changed = null)
    {
        public string Sign => sign;
        public string Old => old;
        public string New => now;
        public string Text => text;
        /// Position in the text sent to be coloured. Separators between hunks have none.
        public int Start => start;
        public bool IsSeparator => start < 0;
        /// Parts that changed inside the line, kept within the text.
        public IEnumerable<TextRange> Changed => (changed ?? []).OfType<JsonArray>()
            .Select(p => (From: p[0]!.GetValue<int>(), To: p[0]!.GetValue<int>() + p[1]!.GetValue<int>()))
            .Where(r => r.From < text.Length)
            .Select(r => new TextRange { StartIndex = r.From, Length = Math.Min(r.To, text.Length) - r.From });
        public List<(int Start, int Length, string Kind)> Tokens { get; } = [];
        public override string ToString() => $"{Sign} {Text}";
    }

    static readonly FontFamily mono = new("Cascadia Mono, Consolas");
    readonly MainWindow window;
    /// Lines shown until the user asks for all of them; null shows all. Only the Git view limits them.
    readonly int? limit;
    readonly ListView list;
    readonly TextBlock note = Ui.Text("", secondary: true, wrap: true);
    readonly Button more = new() { FontSize = 12, Margin = new Thickness(0, 4, 0, 4), HorizontalAlignment = HorizontalAlignment.Left };
    readonly Grid linesArea = Ui.Rows(Ui.Rest, Ui.Fit);
    string shown = "";
    string shownPath = "";
    /// Every line of the change, and the diff they come from.
    List<Line> all = [];
    JsonObject? current;
    bool showsAll;
    /// Width of each line-number column; 0 when no line has a number.
    double numberWidth;
    int request;

    /// `limit`: the Git view shows the first lines and a button for the rest.
    public DiffList(MainWindow window, int? limit = null)
    {
        this.window = window;
        this.limit = limit;
        list = new ListView
        {
            SelectionMode = ListViewSelectionMode.Extended,
            ItemTemplate = (DataTemplate)XamlReader.Load("<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid/></DataTemplate>"),
        };
        list.ContainerContentChanging += Fill;
        var copy = new KeyboardAccelerator { Key = VirtualKey.C, Modifiers = VirtualKeyModifiers.Control };
        copy.Invoked += (_, e) =>
        {
            e.Handled = true;
            // In the order of the file, not of the clicks.
            Ui.Copy(string.Join("\n", list.Items.Where(list.SelectedItems.Contains).OfType<Line>().Select(l => l.Text)));
        };
        list.KeyboardAccelerators.Add(copy);
        list.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        note.HorizontalAlignment = HorizontalAlignment.Center;
        note.Margin = new Thickness(10);
        linesArea.Children.Add(list);
        linesArea.Children.Add(note);
        more.Visibility = Visibility.Collapsed;
        more.Click += (_, _) =>
        {
            showsAll = !showsAll;
            ShowLines();
        };
        linesArea.Children.Add(more.At(1));
        Children.Add(linesArea);
        ActualThemeChanged += (_, _) => Repaint();
    }

    public void Show(JsonObject? diff)
    {
        // A refresh often brings the same change: the position must stay.
        var content = diff?.ToJsonString() ?? "";
        if (content == shown) return;
        shown = content;
        var mine = ++request;
        note.Text = "";
        list.ItemsSource = null;
        more.Visibility = Visibility.Collapsed;
        all = [];
        current = diff;
        // A new file starts with the first lines again.
        var path = diff?.Text("path") ?? "";
        if (path != shownPath) showsAll = false;
        shownPath = path;
        if (diff == null) return;
        if (diff.Text("unavailable") is { Length: > 0 } reason)
        {
            note.Text = reason == "binary" ? "Il file non è di testo: il contenuto non viene mostrato." : "Il file è troppo grande per mostrare le differenze.";
            more.Visibility = Visibility.Collapsed;
            return;
        }
        var parsed = new List<Line>();
        var start = 0;
        var widest = 0;
        foreach (var hunk in (diff["hunks"] as JsonArray ?? []).OfType<JsonArray>())
        {
            if (parsed.Count > 0) parsed.Add(new Line("⋯", "", "", "", -1));
            foreach (var line in hunk.OfType<JsonArray>())
            {
                var text = line[3]!.GetValue<string>();
                if (text.Length > MaxLineLength) text = text[..MaxLineLength] + "…";
                parsed.Add(new Line(line[0]!.GetValue<string>(), line[1]?.ToString() ?? "", line[2]?.ToString() ?? "", text, start, line.Count > 4 ? line[4] as JsonArray : null));
                start += text.Length + 1;
                widest = Math.Max(widest, Math.Max(line[1]?.ToString().Length ?? 0, line[2]?.ToString().Length ?? 0));
            }
        }
        numberWidth = widest == 0 ? 0 : (widest + 1) * 8.0;
        if (parsed.All(l => l.IsSeparator))
        {
            note.Text = "Nessuna differenza";
            return;
        }
        all = parsed;
        ShowLines();
        Colour(mine, path, parsed);
    }

    /// The lines on screen: all of them, or the first ones up to the limit, with the button that shows the rest.
    void ShowLines()
    {
        var total = all.Count(l => !l.IsSeparator);
        var cut = limit is { } max && !showsAll && total > max;
        list.ItemsSource = cut ? Head(all, limit!.Value) : all;
        if (limit is { } count && total > count && current?.Text("unavailable") is not { Length: > 0 })
        {
            more.Content = showsAll ? "Mostra meno" : $"Mostra tutte le {total} righe";
            more.Visibility = Visibility.Visible;
        }
        else more.Visibility = Visibility.Collapsed;
    }

    /// The first `max` lines, and the separators between them; a separator never ends the list.
    static List<Line> Head(List<Line> all, int max)
    {
        var shown = new List<Line>();
        var count = 0;
        foreach (var line in all)
        {
            if (!line.IsSeparator)
            {
                if (count == max) break;
                count++;
            }
            shown.Add(line);
        }
        while (shown.Count > 0 && shown[^1].IsSeparator) shown.RemoveAt(shown.Count - 1);
        return shown;
    }

    async void Colour(int mine, string path, List<Line> lines)
    {
        try
        {
            var code = lines.Where(l => l.Start >= 0).ToList();
            var found = await window.Store.Engine.Ask("code.tokens", new() { ["path"] = path, ["text"] = string.Join("\n", code.Select(l => l.Text)) });
            if (mine != request || found["tokens"] is not JsonArray { Count: > 0 } tokens) return;
            var i = 0;
            foreach (var token in tokens.OfType<JsonArray>())
            {
                int start = token[0]!.GetValue<int>(), end = start + token[1]!.GetValue<int>();
                while (i < code.Count - 1 && code[i].Start + code[i].Text.Length < start) i++;
                // A comment may span several lines.
                for (var j = i; j < code.Count && code[j].Start < end; j++)
                {
                    int from = Math.Max(start, code[j].Start) - code[j].Start, to = Math.Min(end - code[j].Start, code[j].Text.Length);
                    if (to > from) code[j].Tokens.Add((from, to - from, token[2]!.GetValue<string>()));
                }
            }
            Repaint();
        }
        catch (EngineException) { } // the change stays without colours
    }

    /// The rows on screen are already built.
    void Repaint()
    {
        foreach (var line in all) if (list.ContainerFromItem(line) is ListViewItem { ContentTemplateRoot: Grid cell }) Fill(cell, line);
    }

    void Fill(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        cell.Children.Clear();
        if (e.InRecycleQueue || e.Item is not Line line) return;
        e.Handled = true;
        e.ItemContainer.MinHeight = 0;
        e.ItemContainer.Padding = new Thickness(0);
        e.ItemContainer.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Fill(cell, line);
    }

    void Fill(Grid cell, Line line)
    {
        cell.Children.Clear();
        if (cell.ColumnDefinitions.Count == 0)
        {
            for (var i = 0; i < 4; i++) cell.ColumnDefinitions.Add(new ColumnDefinition());
        }
        cell.ColumnDefinitions[0].Width = new GridLength(numberWidth);
        cell.ColumnDefinitions[1].Width = new GridLength(numberWidth);
        cell.ColumnDefinitions[2].Width = new GridLength(14);
        cell.ColumnDefinitions[3].Width = Ui.Rest;
        if (line.IsSeparator)
        {
            cell.Background = Ui.Tint(24);
            var dots = Code("⋯");
            dots.Opacity = 0.65;
            dots.Margin = new Thickness(8, 0, 0, 0);
            cell.Children.Add(dots.At(0, 3));
            return;
        }
        cell.Background = line.Sign switch { "+" => Ui.Green(38), "-" => Ui.Red(38), _ => null };
        cell.Children.Add(Number(line.Old));
        var newNumber = Number(line.New);
        newNumber.Margin = new Thickness(0, 0, 4, 0);
        cell.Children.Add(newNumber.At(0, 1));
        var sign = Code(line.Sign == "-" ? "\u2212" : line.Sign == "+" ? "+" : "");
        sign.HorizontalAlignment = HorizontalAlignment.Center;
        cell.Children.Add(sign.At(0, 2));
        var text = Code("");
        text.TextWrapping = TextWrapping.Wrap;
        var position = 0;
        foreach (var (start, length, kind) in line.Tokens)
        {
            if (start < position) continue;
            if (start > position) text.Inlines.Add(new Run { Text = line.Text[position..start] });
            text.Inlines.Add(new Run { Text = line.Text.Substring(start, length), Foreground = Colour(kind) });
            position = start + length;
        }
        if (position < line.Text.Length) text.Inlines.Add(new Run { Text = line.Text[position..] });
        // Without a colour of its own the text under it is black, even on a dark background.
        var changed = new TextHighlighter { Background = line.Sign == "+" ? Ui.Green(90) : Ui.Red(90), Foreground = new SolidColorBrush(ActualTheme == ElementTheme.Dark ? Microsoft.UI.Colors.White : Microsoft.UI.Colors.Black) };
        foreach (var part in line.Changed) changed.Ranges.Add(part);
        if (changed.Ranges.Count > 0) text.TextHighlighters.Add(changed);
        cell.Children.Add(text.At(0, 3));
    }

    Brush Colour(string kind)
    {
        var isDark = ActualTheme == ElementTheme.Dark;
        return new SolidColorBrush(kind switch
        {
            "keyword" => isDark ? Windows.UI.Color.FromArgb(255, 197, 134, 192) : Windows.UI.Color.FromArgb(255, 122, 62, 157),
            "string" => isDark ? Windows.UI.Color.FromArgb(255, 206, 145, 120) : Windows.UI.Color.FromArgb(255, 163, 21, 21),
            "comment" => Windows.UI.Color.FromArgb(255, 128, 138, 128),
            _ => isDark ? Windows.UI.Color.FromArgb(255, 181, 206, 168) : Windows.UI.Color.FromArgb(255, 9, 110, 80),
        });
    }

    static TextBlock Code(string text) => new() { Text = text, FontFamily = mono, FontSize = 12.5, VerticalAlignment = VerticalAlignment.Top };

    static TextBlock Number(string text)
    {
        var number = Code(text);
        number.Opacity = 0.5;
        number.HorizontalAlignment = HorizontalAlignment.Right;
        return number;
    }
}
