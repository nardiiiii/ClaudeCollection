using ClaudeCollection.Updates;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClaudeCollection.Views;

/// A new version, offered above the content until it is installed or dismissed.
sealed partial class UpdateNotice : Grid
{
    readonly InfoBar bar = new() { Severity = InfoBarSeverity.Informational };
    readonly ProgressBar progress = new() { Margin = new Thickness(0, 0, 0, 16) };

    public UpdateNotice(Updater updater, Action install)
    {
        Margin = new Thickness(12);
        bar.ActionButton = Ui.Button("Aggiorna e riavvia", install);
        bar.Content = progress;
        bar.CloseButtonClick += (_, _) => updater.Dismiss();
        Children.Add(bar);
        updater.Changed += () => Show(updater);
        Show(updater);
    }

    void Show(Updater updater)
    {
        var isInstalling = updater.State == Updater.Stage.Installing;
        Visibility = updater.Version == null ? Visibility.Collapsed : Visibility.Visible;
        bar.IsOpen = updater.Version != null;
        bar.Title = $"Versione {updater.Version} disponibile";
        bar.Severity = updater.State == Updater.Stage.Failed ? InfoBarSeverity.Error : InfoBarSeverity.Informational;
        bar.Message = updater.State switch
        {
            Updater.Stage.Installing => "Aggiornamento in corso, l'app si riavvierà.",
            Updater.Stage.Failed => "Aggiornamento non riuscito. Puoi continuare a usare questa versione e riprovare.",
            _ => $"Hai la {updater.InstalledVersion}.",
        };
        bar.IsClosable = !isInstalling;
        bar.ActionButton.Visibility = progress.Visibility = Visibility.Visible;
        if (isInstalling) bar.ActionButton.Visibility = Visibility.Collapsed; else progress.Visibility = Visibility.Collapsed;
        progress.Value = updater.Progress;
    }
}
