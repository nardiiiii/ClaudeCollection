using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;

namespace ClaudeCollection.Views;

/// The saved chats of the selected project.
sealed partial class ProjectPage : Grid
{
    sealed record Saved(string Id, string Title, string LastPrompt, double Date)
    {
        /// What Windows reads aloud.
        public override string ToString() => Title;
    }

    readonly MainWindow window;
    readonly Store store;
    readonly TextBlock name = Ui.Text("", 24, bold: true);
    readonly TextBlock location = Ui.Text("", 12, secondary: true);
    readonly TextBlock message = Ui.Text("", secondary: true, wrap: true);
    readonly StackPanel actions;
    readonly ProgressRing progress = new() { Width = 28, Height = 28 };
    readonly ListView list;
    readonly Button more = Ui.IconButton(Icons.More, "Altre azioni");
    string? path;
    int request;

    public ProjectPage(MainWindow window)
    {
        this.window = window;
        store = window.Store;
        Padding = new Thickness(24, 12, 24, 0);
        foreach (var height in new[] { Ui.Fit, Ui.Rest }) RowDefinitions.Add(new RowDefinition { Height = height });

        actions = Ui.Row(8,
            Ui.Button("Nuova chat", () => Run(p => window.Launch(p)), accent: true),
            Ui.Button("Continua ultima", () => Run(window.ContinueLast)), more);
        var header = Ui.Column(4, name, location, actions);
        actions.Margin = new Thickness(0, 10, 0, 12);
        Children.Add(header);

        list = new ListView
        {
            SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true, Margin = new Thickness(-12, 0, -12, 0),
            ItemTemplate = (DataTemplate)XamlReader.Load("<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid/></DataTemplate>"),
        };
        list.ContainerContentChanging += Fill;
        list.ItemClick += (_, e) => { if (e.ClickedItem is Saved chat) Run(p => window.Launch(p, chat.Id, chat.Title)); };
        Children.Add(list.At(1));
        message.HorizontalAlignment = HorizontalAlignment.Center;
        Children.Add(message.At(1));
        Children.Add(progress.At(1));
        store.ChatListChanged += () => { if (Visibility == Visibility.Visible) _ = Load(); };
    }

    void Run(Func<string, Task> action)
    {
        if (path is { } project) window.Dialogs.Run(() => action(project));
    }

    public void Show(string? project)
    {
        if (!Store.Same(project, path)) list.ItemsSource = null;
        path = project;
        actions.Visibility = project == null ? Visibility.Collapsed : Visibility.Visible;
        name.Text = project == null ? "" : Path.GetFileName(project.TrimEnd('\\'));
        location.Text = project ?? "";
        progress.IsActive = false;
        message.Text = project == null ? "Scegli un progetto dalla barra laterale per vedere le sue chat." : "";
        if (project == null) return;
        more.Flyout = Sidebar.ProjectMenu(window, project);
        _ = Load();
    }

    async Task Load()
    {
        if (path is not { } project) return;
        var mine = ++request;
        progress.IsActive = list.ItemsSource == null;
        try
        {
            var found = await store.Engine.Ask("chats.list", new() { ["path"] = project });
            if (mine != request) return;
            var chats = found.List("chats").Select(c => new Saved(c.Text("id"), c.Text("title"), c.Text("lastPrompt"), c.Number("date"))).ToList();
            if (list.ItemsSource is not List<Saved> shown || !shown.SequenceEqual(chats)) list.ItemsSource = chats;
            message.Text = chats.Count == 0 ? "Nessuna chat in questo progetto. Iniziane una con “Nuova chat”." : "";
        }
        catch (EngineException e) { if (mine == request) message.Text = e.Message; }
        finally { if (mine == request) progress.IsActive = false; }
    }

    void Fill(ListViewBase sender, ContainerContentChangingEventArgs e)
    {
        if (e.ItemContainer.ContentTemplateRoot is not Grid cell) return;
        cell.Children.Clear();
        cell.ColumnDefinitions.Clear();
        e.ItemContainer.ContextFlyout = null;
        if (e.InRecycleQueue || e.Item is not Saved chat) return;
        e.Handled = true;
        e.ItemContainer.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        foreach (var width in new[] { Ui.Rest, Ui.Fit }) cell.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        cell.Padding = new Thickness(0, 8, 0, 8);
        cell.ColumnSpacing = 16;
        var texts = Ui.Column(2, Ui.Text(OneLine(chat.Title)));
        if (chat.LastPrompt != "" && chat.LastPrompt != chat.Title) texts.Children.Add(Ui.Text(OneLine(chat.LastPrompt), 12, secondary: true));
        cell.Children.Add(texts);
        cell.Children.Add(Ui.Text(Ui.Date(chat.Date), 12, secondary: true).At(0, 1));
        var menu = new MenuFlyout();
        menu.Items.Add(Ui.Item("Riprendi", () => Run(p => window.Launch(p, chat.Id, chat.Title)), Icons.Chat));
        menu.Items.Add(Ui.Item("Riprendi nel terminale", () => Run(p => window.LaunchInTerminal(p, chat.Id))));
        menu.Items.Add(Ui.Item("Copia ID", () => Ui.Copy(chat.Id), Icons.Copy));
        e.ItemContainer.ContextFlyout = menu;
    }

    static string OneLine(string text)
    {
        var line = string.Join(' ', text.Split((char[]?)null, 60, StringSplitOptions.RemoveEmptyEntries));
        return line.Length > 300 ? line[..300] : line;
    }
}
