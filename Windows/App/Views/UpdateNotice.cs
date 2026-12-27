using ClaudeCollection.Updates;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace ClaudeCollection.Views;

/// A new version, offered in a card over the top right corner until it is installed or dismissed.
sealed partial class UpdateNotice : Grid
{
    readonly Button offer = new() { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(0) };
    readonly FontIcon icon = new() { Glyph = Icons.Download, FontSize = 20, VerticalAlignment = VerticalAlignment.Top };
    readonly TextBlock title = Ui.Text("", 14, bold: true), detail = Ui.Text("", 12, secondary: true);
    readonly ProgressBar progress = new() { Margin = new Thickness(0, 8, 0, 0) };
    readonly Button close;
    readonly Border card = new() { CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), Padding = new Thickness(12), MinWidth = 280 };

    public UpdateNotice(Updater updater, Action install)
    {
        Margin = new Thickness(12);
        HorizontalAlignment = HorizontalAlignment.Right;
        VerticalAlignment = VerticalAlignment.Top;
        Ui.Themed(card, "SolidBackgroundFillColorQuarternaryBrush", brush => card.Background = brush);
        Ui.Themed(card, "CardStrokeColorDefaultBrush", brush => card.BorderBrush = brush);
        Ui.Themed(icon, "AccentTextFillColorPrimaryBrush", brush => icon.Foreground = brush);

        offer.Content = Ui.Row(12, icon, Ui.Column(2, title, detail));
        offer.VerticalAlignment = VerticalAlignment.Top;
        offer.Click += (_, _) => install();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(offer, "Aggiorna e riavvia");
        close = Ui.IconButton(Icons.Close, "Chiudi avviso di aggiornamento", updater.Dismiss, size: 12);
        close.VerticalAlignment = VerticalAlignment.Top;

        var top = Ui.Columns(Ui.Rest, Ui.Fit);
        top.Children.Add(offer.At(0, 0));
        top.Children.Add(close.At(0, 1));
        card.Child = Ui.Column(0, top, progress);
        Children.Add(card);

        updater.Changed += () => Show(updater);
        Show(updater);
    }

    void Show(Updater updater)
    {
        var isInstalling = updater.State == Updater.Stage.Installing;
        Visibility = updater.Version == null ? Visibility.Collapsed : Visibility.Visible;
        title.Text = $"Versione {updater.Version} disponibile";
        detail.Text = updater.State switch
        {
            Updater.Stage.Installing => "Aggiornamento in corso, l'app si riavvierà",
            Updater.Stage.Failed => "Aggiornamento non riuscito",
            _ => "Clicca per aggiornare e riavviare",
        };
        offer.IsEnabled = !isInstalling;
        close.IsEnabled = !isInstalling;
        progress.Visibility = isInstalling ? Visibility.Visible : Visibility.Collapsed;
        progress.Value = updater.Progress;
    }
}
