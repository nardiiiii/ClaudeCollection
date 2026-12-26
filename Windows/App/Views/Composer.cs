using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.Windows.Storage.Pickers;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Streams;
using Windows.System;
using Windows.UI.Core;

namespace ClaudeCollection.Views;

/// Where the user writes, with the "/" list and the attachments.
sealed partial class Composer : Grid
{
    readonly MainWindow window;
    readonly Store store;
    readonly TextBox text = new()
    {
        AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 220, PlaceholderText = "Scrivi a Claude. / per i comandi, Maiusc+Invio per andare a capo",
    };
    readonly Button send, stop;
    readonly Action switchSurface;
    readonly StackPanel attachments = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    readonly ListView commands = new() { MaxHeight = 260, SelectionMode = ListViewSelectionMode.Single, IsItemClickEnabled = true, Visibility = Visibility.Collapsed };
    List<JsonObject> found = [];
    ChatState? chat;
    bool isLoading, isSending;
    int search;
    /// Position among the sent messages while the user goes through them; null while writing.
    int? recalled;
    string beforeRecall = "";

    /// `switchSurface` moves the chat to the terminal.
    public Composer(MainWindow window, Action switchSurface)
    {
        this.switchSurface = switchSurface;
        this.window = window;
        store = window.Store;
        RowSpacing = 6;
        ColumnSpacing = 6;
        foreach (var height in new[] { Ui.Fit, Ui.Fit, Ui.Fit }) RowDefinitions.Add(new RowDefinition { Height = height });
        foreach (var width in new[] { Ui.Fit, Ui.Rest, Ui.Fit }) ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        SetColumnSpan(commands, 3);
        SetColumnSpan(attachments, 3);
        commands.Background = Ui.Tint(24);
        commands.CornerRadius = new CornerRadius(8);
        Children.Add(commands.At(0));
        Children.Add(attachments.At(1));
        var attach = Ui.IconButton(Icons.Attach, "Allega file", () => window.Dialogs.Run(Pick));
        attach.VerticalAlignment = VerticalAlignment.Bottom;
        Children.Add(attach.At(2));
        Children.Add(text.At(2, 1));
        send = Ui.IconButton(Icons.Send, "Invia (Invio)", Send);
        stop = Ui.IconButton(Icons.Stop, "Interrompi (Esc)", Interrupt);
        send.VerticalAlignment = stop.VerticalAlignment = VerticalAlignment.Bottom;
        Children.Add(send.At(2, 2));
        Children.Add(stop.At(2, 2));

        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(text, "Messaggio");
        text.PreviewKeyDown += KeyPressed;
        text.TextChanged += (_, _) =>
        {
            if (chat != null && !isLoading) chat.Draft = text.Text;
            // Once changed, a recalled message is a new one.
            if (recalled is { } i && !(i < chat?.Sent.Count && Lines(chat.Sent[i].Text) == Lines(text.Text))) recalled = null;
            Update();
            Search();
        };
        text.SelectionChanged += (_, _) => { if (commands.Visibility == Visibility.Visible) Search(); };
        text.Paste += Paste;
        commands.ItemClick += (_, e) => Choose(commands.Items.IndexOf(e.ClickedItem));

        AllowDrop = true;
        DragOver += (_, e) => { if (e.DataView.Contains(StandardDataFormats.StorageItems)) e.AcceptedOperation = DataPackageOperation.Link; };
        Drop += async (_, e) =>
        {
            if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            var deferral = e.GetDeferral();
            Attach((await e.DataView.GetStorageItemsAsync()).Select(i => i.Path));
            deferral.Complete();
        };
    }

    /// Later, when a dialog that is closing has given the focus back.
    public void FocusText() => DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => text.Focus(FocusState.Programmatic));

    public void Show(ChatState? shown)
    {
        chat = shown;
        isLoading = true;
        text.Text = shown?.Draft ?? "";
        text.SelectionStart = text.Text.Length;
        recalled = null;
        isLoading = false;
        CloseCommands();
        ShowAttachments();
        Update();
    }

    public void Update()
    {
        var f = chat?.Fields ?? [];
        var canStop = f.Flag("canInterrupt");
        stop.Visibility = canStop ? Visibility.Visible : Visibility.Collapsed;
        send.Visibility = canStop ? Visibility.Collapsed : Visibility.Visible;
        send.IsEnabled = !isSending && f.Flag("canSend") && (text.Text.Trim() != "" || chat?.Attachments.Count > 0);
    }

    void KeyPressed(object sender, KeyRoutedEventArgs e)
    {
        var isShift = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
        var isListOpen = commands.Visibility == Visibility.Visible;
        switch (e.Key)
        {
            case VirtualKey.Enter when !isShift:
                e.Handled = true;
                if (isListOpen) Choose(commands.SelectedIndex); else Send();
                break;
            case VirtualKey.Tab when isListOpen:
                e.Handled = true;
                Choose(commands.SelectedIndex);
                break;
            case VirtualKey.Up or VirtualKey.Down when isListOpen:
                e.Handled = true;
                var next = commands.SelectedIndex + (e.Key == VirtualKey.Up ? -1 : 1);
                commands.SelectedIndex = Math.Clamp(next, 0, found.Count - 1);
                commands.ScrollIntoView(commands.SelectedItem);
                break;
            case VirtualKey.Up when !isShift && Recall(-1): e.Handled = true; break;
            case VirtualKey.Down when !isShift && Recall(1): e.Handled = true; break;
            case VirtualKey.Escape:
                e.Handled = true;
                if (isListOpen) CloseCommands(); else if (stop.Visibility == Visibility.Visible) Interrupt();
                break;
        }
    }

    /// Windows uses its own line endings in text boxes.
    static string Lines(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n');

    /// Only from the beginning going back, or from the end going forward: elsewhere the arrows move the cursor.
    bool Recall(int step)
    {
        if (chat is not { Sent.Count: > 0 } shown) return false;
        if (step < 0 ? text.SelectionStart > 0 && recalled == null : recalled == null) return false;
        if (recalled == null) beforeRecall = text.Text;
        var next = (recalled ?? shown.Sent.Count) + step;
        if (next < 0) return true;
        var isBack = next >= shown.Sent.Count;
        text.Text = isBack ? beforeRecall : shown.Sent[next].Text;
        text.SelectionStart = text.Text.Length;
        recalled = isBack ? null : next;
        return true;
    }

    void Send()
    {
        if (chat is not { } to || !send.IsEnabled) return;
        window.Dialogs.Run(async () =>
        {
            isSending = true;
            Update();
            try
            {
                var message = Lines(text.Text);
                await store.Ask(to.Id, "chat.send", new() { ["text"] = message, ["files"] = to.Attachments.Array() });
                // Only now, so that a refused message is not lost.
                to.Draft = "";
                to.Attachments.Clear();
                if (chat == to) Show(to);
            }
            catch (EngineException e) when (e.Code == "terminalOnly") { await OfferTerminal(e.Message); }
            finally { isSending = false; Update(); }
        });
    }

    async Task OfferTerminal(string message)
    {
        if (await window.Dialogs.Confirm("Questo comando funziona solo nel terminale", message, "Apri il terminale incorporato")) switchSurface();
    }

    void Interrupt()
    {
        if (chat is { } shown) window.Dialogs.Run(() => store.Ask(shown.Id, "chat.interrupt"));
    }

    // The "/" list

    async void Search()
    {
        var mine = ++search;
        if (chat is not { } shown || !text.Text.Contains('/')) { CloseCommands(); return; }
        try
        {
            var result = await store.Ask(shown.Id, "composer.search", new() { ["text"] = text.Text, ["cursor"] = text.SelectionStart });
            if (mine != search) return;
            found = result.Flag("open") ? result.List("commands").ToList() : [];
            if (found.Count == 0) { CloseCommands(); return; }
            commands.Items.Clear();
            foreach (var command in found)
            {
                var line = Ui.Columns(Ui.Fit, Ui.Rest);
                line.ColumnSpacing = 12;
                line.Children.Add(Ui.Text($"/{command.Text("name")} {command.Text("argumentHint")}".Trim(), 13, bold: true));
                line.Children.Add(Ui.Text((command.Flag("isTerminalOnly") ? "Solo nel terminale. " : "") + command.Text("description").ReplaceLineEndings(" "), 12, secondary: true).At(0, 1));
                commands.Items.Add(line);
            }
            commands.SelectedIndex = 0;
            commands.Visibility = Visibility.Visible;
        }
        catch (EngineException) { CloseCommands(); }
    }

    void Choose(int index)
    {
        if (index < 0 || index >= found.Count) return;
        // The command being written goes from its slash to the cursor.
        var cursor = Math.Min(text.SelectionStart, text.Text.Length);
        var start = cursor == 0 ? -1 : text.Text.LastIndexOf('/', cursor - 1);
        if (start < 0) return;
        var written = "/" + found[index].Text("name") + " ";
        text.Text = text.Text[..start] + written + text.Text[cursor..].TrimStart(' ');
        text.SelectionStart = start + written.Length;
        CloseCommands();
        FocusText();
    }

    void CloseCommands()
    {
        search++;
        commands.Visibility = Visibility.Collapsed;
        found = [];
    }

    // Attachments: they are linked, only pasted pictures are saved

    async Task Pick()
    {
        var files = await new FileOpenPicker(window.AppWindow.Id) { FileTypeFilter = { "*" } }.PickMultipleFilesAsync();
        Attach(files.Select(f => f.Path));
    }

    void Attach(IEnumerable<string> paths)
    {
        if (chat is not { } to) return;
        foreach (var path in paths) if (path != "" && !to.Attachments.Contains(path)) to.Attachments.Add(path);
        ShowAttachments();
        Update();
    }

    void ShowAttachments()
    {
        attachments.Children.Clear();
        if (chat is not { } shown) return;
        foreach (var path in shown.Attachments)
        {
            var name = Ui.Text(Path.GetFileName(path), 12);
            name.MaxWidth = 200;
            var chip = new Border
            {
                Background = Ui.Tint(32), CornerRadius = new CornerRadius(6), Padding = new Thickness(8, 0, 0, 0),
                Child = Ui.Row(2, name, Ui.IconButton(Icons.Close, "Togli", () => { shown.Attachments.Remove(path); ShowAttachments(); Update(); }, 9)),
            };
            ToolTipService.SetToolTip(chip, path);
            attachments.Children.Add(chip);
        }
    }

    void Paste(object sender, TextControlPasteEventArgs e)
    {
        var content = Clipboard.GetContent();
        if (content.Contains(StandardDataFormats.StorageItems))
        {
            e.Handled = true;
            window.Dialogs.Run(async () => Attach((await content.GetStorageItemsAsync()).Select(i => i.Path)));
        }
        else if (content.Contains(StandardDataFormats.Bitmap) && !content.Contains(StandardDataFormats.Text))
        {
            e.Handled = true;
            window.Dialogs.Run(async () => Attach(new[] { await SavePicture(content) }));
        }
    }

    static async Task<string> SavePicture(DataPackageView content)
    {
        var folder = Directory.CreateDirectory(Path.Combine(Log.Folder, "Allegati")).FullName;
        var path = Path.Combine(folder, $"Immagine {DateTime.Now:yyyy-MM-dd HH.mm.ss.fff}.png");
        using var source = await (await content.GetBitmapAsync()).OpenReadAsync();
        var decoder = await Windows.Graphics.Imaging.BitmapDecoder.CreateAsync(source);
        using var picture = await decoder.GetSoftwareBitmapAsync();
        using var target = new InMemoryRandomAccessStream();
        var encoder = await Windows.Graphics.Imaging.BitmapEncoder.CreateAsync(Windows.Graphics.Imaging.BitmapEncoder.PngEncoderId, target);
        encoder.SetSoftwareBitmap(picture);
        await encoder.FlushAsync();
        target.Seek(0);
        await using var file = File.Create(path);
        await target.AsStreamForRead().CopyToAsync(file);
        return path;
    }
}
