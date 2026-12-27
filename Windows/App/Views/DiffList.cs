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

/// The lines of a change. Only those on screen are built, so a very long one opens at once. Ctrl+C copies the selected lines.
sealed partial class DiffList : Grid
{
    sealed class Line(string sign, string old, string now, string text, int start, JsonArray? changed = null)
    {
        public string Sign => sign;
        public string Old => old;
        public string New => now;
        public string Text => text;
        /// Position in the text sent to be coloured.
        public int Start => start;
        /// Parts that changed inside the line.
        public IEnumerable<TextRange> Changed => (changed ?? []).OfType<JsonArray>().Select(p => new TextRange { StartIndex = p[0]!.GetValue<int>(), Length = p[1]!.GetValue<int>() });
        public List<(int Start, int Length, string Kind)> Tokens { get; } = [];
        public override string ToString() => $"{Sign} {Text}";
    }

    static readonly FontFamily mono = new("Cascadia Mono, Consolas");
    readonly MainWindow window;
    readonly ListView list;
    readonly TextBlock note = Ui.Text("", secondary: true, wrap: true);
    string shown = "";
    int request;

    public DiffList(MainWindow window)
    {
        this.window = window;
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
        note.Margin = new Thickness(24);
        Children.Add(list);
        Children.Add(note);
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
        if (diff == null) return;
        if (diff.Text("unavailable") is { Length: > 0 } reason)
        {
            note.Text = reason == "binary" ? "File binario: le differenze non si possono mostrare." : "File troppo grande per mostrare le differenze.";
            return;
        }
        var lines = new List<Line>();
        var start = 0;
        foreach (var hunk in (diff["hunks"] as JsonArray ?? []).OfType<JsonArray>())
        {
            if (lines.Count > 0) lines.Add(new Line("⋯", "", "", "", -1));
            foreach (var line in hunk.OfType<JsonArray>())
            {
                var text = line[3]!.GetValue<string>();
                lines.Add(new Line(line[0]!.GetValue<string>(), line[1]?.ToString() ?? "", line[2]?.ToString() ?? "", text, start, line.Count > 4 ? line[4] as JsonArray : null));
                start += text.Length + 1;
            }
        }
        if (lines.Count == 0) note.Text = "Nessuna riga cambiata.";
        list.ItemsSource = lines;
        Colour(mine, diff.Text("path"), lines);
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
            // The rows on screen are already built.
            foreach (var line in lines) if (list.ContainerFromItem(line) is ListViewItem { ContentTemplateRoot: Grid cell }) Fill(cell, line);
        }
        catch (EngineException) { } // the change stays without colours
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
            foreach (var width in new[] { new GridLength(44), new GridLength(44), new GridLength(20), Ui.Rest }) cell.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        }
        cell.Background = line.Sign switch { "+" => Ui.Green(38), "-" => Ui.Red(38), _ => null };
        cell.Children.Add(Number(line.Old));
        cell.Children.Add(Number(line.New).At(0, 1));
        var sign = Code(line.Sign);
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
        var changed = new TextHighlighter { Background = line.Sign == "+" ? Ui.Green(90) : Ui.Red(90) };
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
