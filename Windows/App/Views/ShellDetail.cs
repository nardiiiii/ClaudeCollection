using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;

namespace ClaudeCollection.Views;

/// A command in the background: what it has written so far, and a way to stop it while it runs.
sealed class ShellDetail(MainWindow window, string chat, string item, string title)
{
    static readonly FontFamily Mono = new("Cascadia Mono, Consolas");

    readonly TextBlock status = Ui.Text("", secondary: true, wrap: true);
    readonly ProgressRing working = new() { Width = 16, Height = 16, IsActive = true };
    readonly Button stop = new() { Content = Ui.Row(6, Ui.Icon(Icons.Stop, 12), Ui.Text("Interrompi")) };
    readonly TextBlock stopError = Ui.Text("Claude Code non ha interrotto il comando.", wrap: true);
    readonly TextBlock command = new()
    {
        FontFamily = Mono, FontSize = 13, TextWrapping = TextWrapping.Wrap, MaxLines = 4,
        TextTrimming = TextTrimming.CharacterEllipsis, IsTextSelectionEnabled = true,
    };
    readonly TextBlock cut = Ui.Text("Sono mostrate solo le ultime righe", secondary: true, wrap: true);
    readonly TextBlock note = Ui.Text("", secondary: true, wrap: true);
    readonly TextBlock output = new() { FontFamily = Mono, FontSize = 12, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
    readonly ScrollViewer scroll = new() { Height = 320 };

    // A request at a time: the refreshes and the stop never overlap.
    readonly SemaphoreSlim gate = new(1);
    ContentDialog? dialog;
    bool dark;
    string? text;
    int size;
    string? shownText;
    string? error;
    bool isRunning;
    bool hasTried;
    bool follow = true;
    double lastOffset;

    public async Task Show()
    {
        dark = window.Content is FrameworkElement { ActualTheme: ElementTheme.Dark };
        stop.Click += (_, _) => _ = Stop();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(stop, "Interrompi");

        // Stays at the bottom while the user is there; new text does not move it.
        scroll.Content = Ui.Column(4, note, output);
        scroll.ViewChanged += (_, _) =>
        {
            if (scroll.VerticalOffset == lastOffset) return;
            lastOffset = scroll.VerticalOffset;
            follow = scroll.VerticalOffset >= scroll.ScrollableHeight - 40;
        };

        var body = Ui.Column(12,
            Ui.Row(8, working, Ui.Column(1, status), stop),
            stopError,
            command,
            cut,
            scroll);
        stopError.Visibility = Visibility.Collapsed;
        cut.Visibility = Visibility.Collapsed;
        stopError.Foreground = Ui.Red();
        stop.Visibility = Visibility.Collapsed;

        // The dialog is as wide as its content.
        body.Width = Math.Clamp((window.Content.XamlRoot?.Size.Width ?? 800) - 120, 320, 680);

        using var closed = new CancellationTokenSource();
        dialog = new ContentDialog { Title = title == "" ? "Comando in background" : title, CloseButtonText = "Chiudi", Content = body };
        dialog.Resources["ContentDialogMaxWidth"] = 760.0;
        dialog.Opened += (_, _) => _ = Follow(closed.Token);
        dialog.Closed += (_, _) => closed.Cancel();
        try { await window.Dialogs.Show(dialog); }
        finally { closed.Cancel(); }
    }

    /// Reads the output every second while the command runs, then once more without a size so that the text is complete.
    async Task Follow(CancellationToken stopped)
    {
        var running = await Read(allowSize: false);
        var sized = false;
        while (running == true)
        {
            try { await Task.Delay(TimeSpan.FromSeconds(1), stopped); }
            catch (OperationCanceledException) { return; }
            running = await Read(allowSize: true);
            sized = true;
        }
        // A failed read (the chat is gone) keeps what is on screen and stops here.
        if (sized && running == false && !stopped.IsCancellationRequested) await Read(allowSize: false);
    }

    /// Null when the chat is gone or the read failed.
    async Task<bool?> Read(bool allowSize)
    {
        await gate.WaitAsync();
        try
        {
            var request = new JsonObject { ["item"] = item };
            // Only with a text on screen: the engine answers "unchanged" when the file has the same size.
            if (allowSize && text != null) request["size"] = size;
            var found = await window.Store.Ask(chat, "chat.shellOutput", request);
            Apply(found);
            return found.Text("outcome") == "running";
        }
        catch (EngineException e)
        {
            error = e.Message;
            hasTried = true;
            Refresh();
            return null;
        }
        finally { gate.Release(); }
    }

    void Apply(JsonObject found)
    {
        isRunning = found.Text("outcome") == "running";
        if (found.Text("title") is { Length: > 0 } latest && dialog is not null) dialog.Title = latest;
        command.Text = found.Text("command");
        status.Text = found.Text("status");
        working.Visibility = isRunning ? Visibility.Visible : Visibility.Collapsed;
        stop.Visibility = isRunning && found.Flag("canStop") ? Visibility.Visible : Visibility.Collapsed;

        // "unchanged" keeps the text on screen; "missing" means the file is gone, so the text stays too.
        if (!found.Flag("unchanged") && !found.Flag("missing") && found["text"] != null)
        {
            text = found.Text("text");
            size = (int)found.Number("size");
            cut.Visibility = found.Flag("isCut") ? Visibility.Visible : Visibility.Collapsed;
        }
        hasTried = true;
        error = null;
        Refresh();
    }

    /// Updates the controls that changed: the text only when it did, so that a selection survives.
    void Refresh()
    {
        var notice = NoticeText();
        if (notice is not null)
        {
            note.Text = notice;
            note.Visibility = Visibility.Visible;
            output.Visibility = Visibility.Collapsed;
        }
        else
        {
            note.Visibility = Visibility.Collapsed;
            output.Visibility = Visibility.Visible;
            if (text != shownText)
            {
                shownText = text;
                output.Inlines.Clear();
                foreach (var inline in AnsiText.Runs(text ?? "", dark)) output.Inlines.Add(inline);
                // Only new text moves the view, and only when the user was at the bottom.
                if (follow)
                {
                    scroll.UpdateLayout();
                    scroll.ChangeView(null, scroll.ScrollableHeight, null, true);
                }
            }
        }
    }

    string? NoticeText()
    {
        if (error is not null && text is null) return error;
        if (text is null)
        {
            if (!hasTried) return null;
            return isRunning ? "Ancora nessun output" : "Output non più disponibile";
        }
        if (text.Length > 0) return null;
        return isRunning ? "Ancora nessun output" : "Nessun output";
    }

    async Task Stop()
    {
        stop.IsEnabled = false;
        stopError.Visibility = Visibility.Collapsed;
        await gate.WaitAsync();
        try { await window.Store.Ask(chat, "chat.stopTask", new() { ["item"] = item }); }
        catch (EngineException) { stopError.Visibility = Visibility.Visible; }
        finally
        {
            gate.Release();
            stop.IsEnabled = true;
        }
    }
}
