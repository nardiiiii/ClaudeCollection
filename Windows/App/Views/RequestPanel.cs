using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;

namespace ClaudeCollection.Views;

/// A request from Claude. It is made of native controls, so nothing written in the conversation can imitate or press them,
/// and no button answers to Enter, so typing can never approve an action by mistake.
sealed partial class RequestPanel : Grid
{
    static readonly FontFamily mono = new("Cascadia Mono, Consolas");
    readonly MainWindow window;
    string chat = "", shown = "";

    public RequestPanel(MainWindow window)
    {
        this.window = window;
        CornerRadius = new CornerRadius(12);
        BorderThickness = new Thickness(1.5);
        BorderBrush = Ui.Orange();
        Ui.Themed(this, "SolidBackgroundFillColorQuarternaryBrush", b => Background = b);
        Padding = new Thickness(14);
        Visibility = Visibility.Collapsed;
    }

    public void Show(string chatId, JsonObject? request)
    {
        // The state changes often: what the user is choosing must not be lost.
        var content = request == null ? "" : chatId + request.ToJsonString();
        if (content == shown) return;
        shown = content;
        chat = chatId;
        Visibility = request == null ? Visibility.Collapsed : Visibility.Visible;
        Children.Clear();
        if (request == null) return;
        var waiting = Ui.Icon(Icons.Waiting);
        waiting.Foreground = Ui.Orange();
        var panel = Ui.Column(12, Ui.Row(6, waiting, Ui.Text("Claude aspetta una tua risposta", 13, secondary: true)));
        switch (request.Text("kind"))
        {
            case "plan": Plan(panel, request); break;
            case "question": Questions(panel, request); break;
            default: Permission(panel, request); break;
        }
        Children.Add(panel);
    }

    void Answer(JsonObject request, string decision, JsonObject? answers = null)
    {
        var o = new JsonObject { ["request"] = request.Text("id"), ["decision"] = decision };
        if (answers != null) o["answers"] = answers;
        var to = chat;
        window.Dialogs.Run(async () =>
        {
            try { await window.Store.Ask(to, "chat.answer", o); }
            catch (EngineException e) when (e.Code == "staleRequest") { } // already closed by Claude
        });
    }

    void Permission(StackPanel panel, JsonObject request)
    {
        var title = request.Text("title");
        panel.Children.Add(Ui.Row(8, Ui.Icon(Icons.For(request.Text("symbol")), 16), Ui.Text("Claude chiede il permesso: " + title.ToLower(), 15, bold: true, wrap: true)));
        var isPreparing = request.Flag("isDiffPending");
        if (isPreparing) panel.Children.Add(Ui.Row(8, new ProgressRing { Width = 16, Height = 16, MinWidth = 16, MinHeight = 16 }, Ui.Text("Preparo le differenze…", secondary: true)));
        else if (request["diff"] is JsonObject diff) panel.Children.Add(Diff(diff));
        else panel.Children.Add(Scrolling(Plain(request.Text("details")), 200));

        var allow = Ui.Button("Approva", () => Answer(request, "allow"), accent: true);
        allow.IsEnabled = !isPreparing;
        var buttons = Ui.Columns(Ui.Fit, Ui.Fit, Ui.Rest, Ui.Fit);
        buttons.ColumnSpacing = 8;
        buttons.Children.Add(allow);
        buttons.Children.Add(Ui.Button("Rifiuta", () => Answer(request, "deny")).At(0, 1));
        if (request["similar"] is JsonObject similar)
        {
            var isRules = similar.Text("kind") == "rules";
            if (isRules)
            {
                panel.Children.Add(Ui.Text("“Approva simili” vale solo in questa chat, per:", 12, secondary: true, wrap: true));
                panel.Children.Add(Scrolling(Plain(similar.Text("description")), 120));
            }
            var allowSimilar = Ui.Button(isRules ? "Approva simili in questa chat" : "Approva e accetta le modifiche ai file in questa chat", () => Answer(request, "allowSimilar"));
            allowSimilar.IsEnabled = !isPreparing;
            buttons.Children.Add(allowSimilar.At(0, 3));
            // In a narrow window it goes below the others.
            buttons.RowDefinitions.Add(new RowDefinition { Height = Ui.Fit });
            buttons.RowDefinitions.Add(new RowDefinition { Height = Ui.Fit });
            buttons.SizeChanged += (_, e) =>
            {
                var isNarrow = e.NewSize.Width < 560;
                allowSimilar.At(isNarrow ? 1 : 0, isNarrow ? 0 : 3).Margin = new Thickness(0, isNarrow ? 8 : 0, 0, 0);
                SetColumnSpan(allowSimilar, isNarrow ? 4 : 1);
            };
        }
        panel.Children.Add(buttons);
    }

    void Plan(StackPanel panel, JsonObject request)
    {
        panel.Children.Add(Ui.Row(8, Ui.Icon(Icons.List, 16), Ui.Text("Piano proposto da Claude", 15, bold: true)));
        panel.Children.Add(Scrolling(MarkdownBlock.Show(request.Text("plan")), 300));
        panel.Children.Add(Ui.Row(8, Ui.Button("Approva", () => Answer(request, "allow"), accent: true),
            Ui.Button("Continua a pianificare", () => Answer(request, "deny"))));
    }

    void Questions(StackPanel panel, JsonObject request)
    {
        var readers = new List<(string Question, Func<string> Answer)>();
        var send = Ui.Button("Invia risposta", () => { }, accent: true);
        void Check() => send.IsEnabled = readers.All(r => r.Answer() != "");
        var list = Ui.Column(16);
        foreach (var question in request.List("questions"))
        {
            var several = question.Flag("allowsSeveral");
            var block = Ui.Column(6, Ui.Text(question.Text("text"), 15, bold: true, wrap: true));
            var buttons = new List<(Microsoft.UI.Xaml.Controls.Primitives.ToggleButton Button, string Label)>();
            var other = new TextBox { PlaceholderText = "Altra risposta" };
            var group = Guid.NewGuid().ToString();
            foreach (var option in question.List("options"))
            {
                var label = Ui.Column(1, Ui.Text(option.Text("label"), wrap: true));
                if (option.Text("description") != "") label.Children.Add(Ui.Text(option.Text("description"), 12, secondary: true, wrap: true));
                Microsoft.UI.Xaml.Controls.Primitives.ToggleButton button = several ? new CheckBox { Content = label } : new RadioButton { Content = label, GroupName = group };
                // Shown under the option while it is chosen.
                var preview = option.Text("preview") == "" ? null : new Border { Child = Scrolling(Plain(option.Text("preview")), 200), Background = Ui.Tint(24), CornerRadius = new CornerRadius(8), Padding = new Thickness(10), Visibility = Visibility.Collapsed };
                button.Checked += (_, _) => { if (preview != null) preview.Visibility = Visibility.Visible; if (!several) other.Text = ""; Check(); };
                button.Unchecked += (_, _) => { if (preview != null) preview.Visibility = Visibility.Collapsed; Check(); };
                buttons.Add((button, option.Text("label")));
                block.Children.Add(button);
                if (preview != null) block.Children.Add(preview);
            }
            other.TextChanged += (_, _) =>
            {
                if (!several && other.Text != "") foreach (var (button, _) in buttons) button.IsChecked = false;
                Check();
            };
            block.Children.Add(other);
            list.Children.Add(block);
            readers.Add((question.Text("text"), () => string.Join(", ",
                buttons.Where(b => b.Button.IsChecked == true).Select(b => b.Label).Append(other.Text.Trim()).Where(t => t != ""))));
        }
        send.Click += (_, _) =>
        {
            var answers = new JsonObject();
            foreach (var (question, answer) in readers) answers[question] = answer();
            Answer(request, "answer", answers);
        };
        Check();
        panel.Children.Add(Scrolling(list, 380));
        panel.Children.Add(Ui.Row(8, send, Ui.Button("Non rispondere", () => Answer(request, "deny"))));
    }

    static ScrollViewer Scrolling(UIElement content, double height) => new() { Content = content, MaxHeight = height, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Padding = new Thickness(0, 0, 14, 0) };

    static TextBlock Plain(string text) => new() { Text = text, FontFamily = mono, FontSize = 12.5, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };

    /// The first lines, then all of them on request: the button says how many there are, because the user is approving them.
    static UIElement Diff(JsonObject diff)
    {
        const int limit = 400;
        var kind = diff.Text("kind") switch { "created" => "File nuovo", "deleted" => "File eliminato", "renamed" => "File rinominato", _ => "" };
        var added = Ui.Text($"+{diff.Number("added")}", 12);
        added.Foreground = Ui.Green();
        var removed = Ui.Text($"−{diff.Number("removed")}", 12);
        removed.Foreground = Ui.Red();
        var head = Ui.Columns(Ui.Rest, Ui.Fit, Ui.Fit, Ui.Fit);
        head.ColumnSpacing = 8;
        head.Children.Add(Ui.Text(diff.Text("shownPath"), 13, bold: true, wrap: true));
        head.Children.Add(Ui.Text(kind, 12, secondary: true).At(0, 1));
        head.Children.Add(added.At(0, 2));
        head.Children.Add(removed.At(0, 3));
        if (diff.Text("unavailable") is { Length: > 0 } reason)
            return Ui.Column(6, head, Ui.Text(reason == "binary" ? "Il file non è di testo: il contenuto non viene mostrato." : "Il file è troppo grande per mostrare le differenze.", wrap: true));
        var hunks = (diff["hunks"] as JsonArray ?? []).OfType<JsonArray>().ToList();
        var total = hunks.Sum(h => h.Count);
        if (total == 0) return Ui.Column(6, head, Ui.Text("Nessuna differenza", secondary: true));
        var lines = Scrolling(Lines(hunks, limit), 360);
        var result = Ui.Column(6, head, lines);
        if (total <= limit) return result;
        var isWhole = false;
        Button more = null!;
        more = Ui.Button($"Mostra tutte le {total} righe", () =>
        {
            isWhole = !isWhole;
            lines.Content = Lines(hunks, isWhole ? int.MaxValue : limit);
            more.Content = isWhole ? "Mostra meno" : $"Mostra tutte le {total} righe";
        });
        result.Children.Add(more);
        return result;
    }

    static RichTextBlock Lines(List<JsonArray> hunks, int limit)
    {
        var block = new RichTextBlock { FontFamily = mono, FontSize = 12.5, TextWrapping = TextWrapping.Wrap };
        var paragraph = new Paragraph();
        block.Blocks.Add(paragraph);
        var count = 0;
        foreach (var hunk in hunks)
        {
            if (count >= limit) break;
            if (count > 0) paragraph.Inlines.Add(new Run { Text = "⋯\n" });
            foreach (var line in hunk.OfType<JsonArray>())
            {
                if (++count > limit) break;
                var sign = line[0]!.GetValue<string>();
                var number = (sign == "-" ? line[1] : line[2])?.ToString() ?? "";
                var run = new Run { Text = $"{number,5} {(sign == "-" ? "−" : sign)} {line[3]!.GetValue<string>()}\n" };
                if (sign == "+") run.Foreground = Ui.Green();
                else if (sign == "-") run.Foreground = Ui.Red();
                paragraph.Inlines.Add(run);
            }
        }
        return block;
    }
}
