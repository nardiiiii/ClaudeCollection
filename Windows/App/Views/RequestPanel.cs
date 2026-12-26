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
        CornerRadius = new CornerRadius(8);
        BorderThickness = new Thickness(1.5);
        BorderBrush = Ui.Orange();
        Background = Ui.Tint(24);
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
        var panel = Ui.Column(12, Ui.Text("Claude aspetta una tua risposta", 13, secondary: true));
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
        panel.Children.Add(Ui.Text("Claude chiede il permesso: " + (title == "" ? "" : char.ToLower(title[0]) + title[1..]), 15, bold: true, wrap: true));
        var isPreparing = request.Flag("isDiffPending");
        if (isPreparing) panel.Children.Add(Ui.Row(8, new ProgressRing { Width = 16, Height = 16, MinWidth = 16, MinHeight = 16 }, Ui.Text("Preparo le differenze…", secondary: true)));
        else if (request["diff"] is JsonObject diff) panel.Children.Add(Diff(diff));
        else panel.Children.Add(Scrolling(Plain(request.Text("details")), 200));

        var allow = Ui.Button("Approva", () => Answer(request, "allow"), accent: true);
        allow.IsEnabled = !isPreparing;
        var buttons = Ui.Row(8, allow, Ui.Button("Rifiuta", () => Answer(request, "deny")));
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
            buttons.Children.Add(allowSimilar);
        }
        panel.Children.Add(buttons);
    }

    void Plan(StackPanel panel, JsonObject request)
    {
        panel.Children.Add(Ui.Text("Piano proposto da Claude", 15, bold: true));
        var plan = Ui.Text(request.Text("plan"), wrap: true);
        plan.IsTextSelectionEnabled = true;
        panel.Children.Add(Scrolling(plan, 300));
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
                if (option.Text("preview") != "") ToolTipService.SetToolTip(button, new ToolTip { Content = Plain(option.Text("preview")) });
                button.Checked += (_, _) => { if (!several) other.Text = ""; Check(); };
                button.Unchecked += (_, _) => Check();
                buttons.Add((button, option.Text("label")));
                block.Children.Add(button);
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

    /// All the lines, or a clear sign that some are missing: the user is approving them.
    static UIElement Diff(JsonObject diff)
    {
        const int limit = 2000;
        var head = Ui.Text($"{diff.Text("shownPath")}   +{diff.Number("added")} −{diff.Number("removed")}", 12, secondary: true);
        if (diff.Text("unavailable") is { Length: > 0 } reason) return Ui.Column(6, head, Ui.Text(reason == "binary" ? "File binario: le differenze non si possono mostrare." : "File troppo grande per mostrare le differenze.", wrap: true));
        var block = new RichTextBlock { FontFamily = mono, FontSize = 12.5, TextWrapping = TextWrapping.Wrap };
        var paragraph = new Paragraph();
        block.Blocks.Add(paragraph);
        var count = 0;
        foreach (var hunk in (diff["hunks"] as JsonArray ?? []).OfType<JsonArray>())
        {
            if (count > 0) paragraph.Inlines.Add(new Run { Text = "⋯\n" });
            foreach (var line in hunk.OfType<JsonArray>())
            {
                if (++count > limit) break;
                var sign = line[0]!.GetValue<string>();
                var number = (sign == "-" ? line[1] : line[2])?.ToString() ?? "";
                var run = new Run { Text = $"{number,5} {sign} {line[3]!.GetValue<string>()}\n" };
                if (sign == "+") run.Foreground = Ui.Green();
                else if (sign == "-") run.Foreground = Ui.Red();
                paragraph.Inlines.Add(run);
            }
        }
        var result = Ui.Column(6, head, Scrolling(block, 360));
        if (count > limit) result.Children.Add(Ui.Text($"Sono mostrate solo le prime {limit} righe: controlla il resto prima di approvare.", 12, wrap: true));
        return result;
    }
}
