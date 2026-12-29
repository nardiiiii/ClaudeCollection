using ClaudeCollection.Engines;
using ClaudeCollection.Shell;
using ClaudeCollection.Updates;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace ClaudeCollection.Views;

/// The settings, in the pages of the Mac: the list on the left opens them on the right. Changes are saved when the dialog closes.
sealed class SettingsDialog(MainWindow window, Updater updater, Notifications notifications)
{
    /// True if the user chose "Aggiorna e riavvia": the caller starts the update once the dialog is gone.
    public async Task<bool> Show()
    {
        var p = window.Store.Preferences;
        var installs = false;

        // Progetti: cartelle base
        var roots = new StackPanel { Spacing = 8 };
        void ListRoots()
        {
            roots.Children.Clear();
            foreach (var path in window.Store.Roots.ToList())
            {
                var row = Ui.Columns(Ui.Rest, Ui.Fit);
                var name = Ui.Columns(Ui.Fit, Ui.Rest);
                name.Children.Add(Ui.Icon(Icons.Folder).At(0, 0));
                var text = Ui.Text(path);
                text.Margin = new Thickness(8, 0, 0, 0);
                ToolTipService.SetToolTip(text, path);
                name.Children.Add(text.At(0, 1));
                row.Children.Add(name.At(0, 0));
                var remove = Ui.Button("Rimuovi", () => window.Dialogs.Run(async () => { await window.Store.RemoveRoot(path); ListRoots(); }));
                ToolTipService.SetToolTip(remove, "Smette di mostrarla: i file non vengono toccati");
                row.Children.Add(remove.At(0, 1));
                roots.Children.Add(row);
            }
        }
        ListRoots();
        var add = Ui.Button("Aggiungi cartella…", () => window.Dialogs.Run(async () => { await window.AddRoot(); ListRoots(); }));

        // Progetti: barra laterale
        var flat = new ToggleSwitch { Header = "Mostra i progetti in un elenco unico", OnContent = "Sì", OffContent = "No", IsOn = p.Flat };

        // Progetti: file
        var hidden = new ToggleSwitch { Header = "Mostra i file nascosti", OnContent = "Sì", OffContent = "No", IsOn = p.ShowHiddenFiles };

        // Claude
        var destination = new ComboBox
        {
            Header = "Apri in", ItemsSource = new List<string> { "In questa app", "Terminale" }, MinWidth = 220,
            SelectedIndex = p.Terminal switch { "app" => 0, "terminal" => 1, _ => -1 }, PlaceholderText = "Chiedi alla prima chat",
        };
        var flags = new TextBox { Header = "Opzioni extra", PlaceholderText = "es. --model opus", Text = p.ExtraFlags };
        var executable = new TextBlock
        {
            Text = "Ricerca in corso…", FontFamily = new FontFamily("Consolas"), IsTextSelectionEnabled = true,
            TextWrapping = TextWrapping.Wrap, Opacity = 0.65,
        };
        var version = Ui.Text("", 12, secondary: true, wrap: true);
        window.Dialogs.Run(async () =>
        {
            var status = await window.Store.Engine.Ask("claude.status");
            var installed = status.Flag("installed");
            executable.Text = installed ? status.Text("path") : "Claude Code non trovato";
            version.Text = installed ? $"Claude Code {status.Text("version")}" : "";
        });

        // Chat
        var list = new ComboBox
        {
            Header = "L'elenco delle chat si apre in", MinWidth = 220, ItemsSource = new List<string> { "Popover", "Barra laterale a destra" },
            SelectedIndex = p.ChatList == "sidebar" ? 1 : 0,
        };
        var notify = new ToggleSwitch { Header = "Avvisami quando Claude finisce o aspetta una risposta", OnContent = "Sì", OffContent = "No", IsOn = p.Notifications };
        var blocked = Ui.Text("Windows non mostra le notifiche di questa app: controlla Impostazioni di Windows > Sistema > Notifiche.", 12, secondary: true, wrap: true);
        void ShowBlocked() => blocked.Visibility = notify.IsOn && notifications.IsBlocked ? Visibility.Visible : Visibility.Collapsed;
        ShowBlocked();
        notify.Toggled += (_, _) => ShowBlocked();
        var stays = new ToggleSwitch { Header = "Chiudendo la finestra, resta attiva vicino all'orologio", OnContent = "Sì", OffContent = "No", IsOn = p.StaysInTray };

        // Chat: Clawd
        var clawd = new ToggleSwitch { Header = "Mostra Clawd sopra il campo dei messaggi", OnContent = "Sì", OffContent = "No", IsOn = p.ShowsClawd };

        // Aggiornamenti
        var outcomeTitle = Ui.Text("", 14, bold: true, wrap: true);
        var outcomeDetail = Ui.Text("", 12, secondary: true, wrap: true);
        var outcome = Ui.Column(4, outcomeTitle, outcomeDetail);
        outcome.Visibility = Visibility.Collapsed;
        var install = Ui.Button("Aggiorna e riavvia", () => { installs = true; window.Dialogs.Dismiss(); }, accent: true);
        install.Visibility = Visibility.Collapsed;
        // Hides the offer here only: the notice over the window stays until the update or its dismissal.
        var later = new Button { Content = "Più tardi", Visibility = Visibility.Collapsed };
        later.Click += (_, _) =>
        {
            install.Visibility = later.Visibility = Visibility.Collapsed;
            outcome.Visibility = Visibility.Collapsed;
        };
        Button check = null!;
        check = Ui.Button(updater.CanInstall ? "Cerca aggiornamenti…" : "Scarica l'ultima versione", () => window.Dialogs.Run(async () =>
        {
            if (!updater.CanInstall) { await Windows.System.Launcher.LaunchUriAsync(new Uri(Updater.Page)); return; }
            check.IsEnabled = false;
            outcome.Visibility = Visibility.Visible;
            outcomeTitle.Text = "Ricerca in corso…";
            outcomeDetail.Text = "";
            install.Visibility = later.Visibility = Visibility.Collapsed;
            try
            {
                var newer = await updater.CheckNow();
                if (newer == null)
                {
                    outcomeTitle.Text = "Nessun aggiornamento";
                    outcomeDetail.Text = $"La versione {updater.InstalledVersion} è la più recente.";
                }
                else
                {
                    outcomeTitle.Text = $"Versione {newer} disponibile";
                    outcomeDetail.Text = $"Hai la {updater.InstalledVersion}. L'app si chiuderà e si riaprirà aggiornata.";
                    install.Visibility = updater.State != Updater.Stage.Installing ? Visibility.Visible : Visibility.Collapsed;
                    later.Visibility = install.Visibility;
                }
            }
            catch (Exception e)
            {
                outcomeTitle.Text = "Impossibile cercare aggiornamenti";
                outcomeDetail.Text = Updater.Explain(e);
            }
            check.IsEnabled = true;
        }));

        (string Id, string Title, string Glyph, UIElement Content)[] pages =
        [
            ("projects", "Progetti", Icons.Folder, Ui.Column(24,
                Section("Cartelle base", Ui.Column(12, roots, add)),
                Section("Barra laterale", Ui.Column(8, flat, Ui.Text("Senza livelli. Le cartelle che contengono progetti compaiono solo se hanno già delle chat o sono tra i preferiti.", 12, secondary: true, wrap: true))),
                Section("File", hidden))),
            ("claude", "Claude", Icons.Terminal, Card(Ui.Column(16, destination, flags, Ui.Column(4, Ui.Text("Eseguibile"), executable, version)))),
            ("chat", "Chat", Icons.Chat, Ui.Column(24,
                Section("Chat nell'app", Ui.Column(12, list, Ui.Column(4, notify, blocked), stays)),
                Section("Clawd", Ui.Column(8, clawd, Ui.Text("Recita quello che Claude sta facendo. Con un clic destro su di lui si apre il guardaroba.", 12, secondary: true, wrap: true))))),
            ("shortcuts", "Scorciatoie", Icons.Keyboard, Ui.Column(12,
                Card(new ShortcutSettings(window.Store.Keys)),
                Ui.Text("Fai clic su una scorciatoia e premi i nuovi tasti: Canc la toglie, Esc annulla. F5 aggiorna sempre.", 12, secondary: true, wrap: true))),
            ("limits", "Limiti", Icons.Gauge, Section("Ore attive", new ActiveHours(window))),
            ("updates", "Aggiornamenti", Icons.Refresh, Card(Ui.Column(12, Ui.Text($"Versione {updater.InstalledVersion}"), Ui.Row(8, check, install, later), outcome))),
        ];

        // The same size for every page, less when the window is smaller.
        var room = window.Content.XamlRoot?.Size ?? new Windows.Foundation.Size(900, 700);
        var scroll = new ScrollViewer { Padding = new Thickness(24, 0, 16, 0) };
        var view = new NavigationView
        {
            PaneDisplayMode = NavigationViewPaneDisplayMode.Left, OpenPaneLength = 180, IsPaneToggleButtonVisible = false, IsSettingsVisible = false,
            IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed, AlwaysShowHeader = false, Content = scroll,
            Width = Math.Clamp(room.Width - 120, 480, 740), Height = Math.Clamp(room.Height - 220, 240, 460),
        };
        // Without the frame it draws around the content: the dialog is already one.
        view.Resources["NavigationViewContentBackground"] = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        view.Resources["NavigationViewContentGridBorderThickness"] = new Thickness(0);
        foreach (var page in pages) view.MenuItems.Add(new NavigationViewItem { Content = page.Title, Icon = Ui.Icon(page.Glyph, 16), Tag = page.Id });
        view.SelectionChanged += (_, e) =>
        {
            if (e.SelectedItemContainer?.Tag is not string id) return;
            p.SettingsPage = id;
            scroll.Content = pages.First(page => page.Id == id).Content;
            scroll.ChangeView(null, 0, null, true);
        };
        view.SelectedItem = view.MenuItems[Math.Max(0, Array.FindIndex(pages, page => page.Id == p.SettingsPage))];

        var dialog = new ContentDialog { Title = "Impostazioni", CloseButtonText = "Fine", Content = view };
        dialog.Resources["ContentDialogMaxWidth"] = 800.0;
        await window.Dialogs.Show(dialog);
        if (destination.SelectedIndex >= 0) p.Terminal = destination.SelectedIndex == 1 ? "terminal" : "app";
        p.ChatList = list.SelectedIndex == 1 ? "sidebar" : "popover";
        p.Flat = flat.IsOn;
        p.ShowHiddenFiles = hidden.IsOn;
        p.Notifications = notify.IsOn;
        p.StaysInTray = stays.IsOn;
        p.ShowsClawd = clawd.IsOn;
        await window.Store.Changed();
        if (flags.Text.Trim() != p.ExtraFlags) await window.Store.SetExtraFlags(flags.Text.Trim());
        return installs;
    }

    /// A titled card: the heading above, the rows inside.
    static StackPanel Section(string heading, UIElement content) => Ui.Column(8, Ui.Text(heading, 14, bold: true), Card(content));

    static Border Card(UIElement content)
    {
        var card = new Border { CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1), Padding = new Thickness(16), Child = content };
        Ui.Themed(card, "CardBackgroundFillColorDefaultBrush", brush => card.Background = brush);
        Ui.Themed(card, "CardStrokeColorDefaultBrush", brush => card.BorderBrush = brush);
        return card;
    }
}
