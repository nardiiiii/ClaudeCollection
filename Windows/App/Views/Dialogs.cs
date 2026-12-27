using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClaudeCollection.Views;

/// Windows allows one dialog at a time in a window.
sealed class Dialogs(FrameworkElement owner)
{
    readonly SemaphoreSlim one = new(1);
    ContentDialog? shown;
    public bool IsOpen => shown != null;

    public async Task<ContentDialogResult> Show(ContentDialog dialog)
    {
        await one.WaitAsync();
        try
        {
            dialog.XamlRoot = owner.XamlRoot;
            // On its own it would keep part of the colours the app started with, if Windows has changed theme since.
            dialog.RequestedTheme = owner.ActualTheme;
            void Follow(FrameworkElement sender, object e) => dialog.RequestedTheme = owner.ActualTheme;
            owner.ActualThemeChanged += Follow;
            dialog.Closed += (_, _) => owner.ActualThemeChanged -= Follow;
            shown = dialog;
            return await dialog.ShowAsync();
        }
        finally { shown = null; one.Release(); }
    }

    /// As if the user had closed it.
    public void Dismiss() => shown?.Hide();

    public Task Tell(string title, string text) => Show(new ContentDialog { Title = title, Content = Ui.Text(text, wrap: true), CloseButtonText = "OK" });

    /// As Tell, with a button that opens the Settings. True if the user chose it.
    public async Task<bool> TellOrSettings(string title, string text) =>
        await Show(new ContentDialog
        {
            Title = title, Content = Ui.Text(text, wrap: true), CloseButtonText = "OK", PrimaryButtonText = "Apri Impostazioni", DefaultButton = ContentDialogButton.Close,
        }) == ContentDialogResult.Primary;

    /// Enter chooses to cancel.
    public async Task<bool> Confirm(string title, string text, string action) =>
        await Show(new ContentDialog
        {
            Title = title, Content = Ui.Text(text, wrap: true), PrimaryButtonText = action, CloseButtonText = "Annulla", DefaultButton = ContentDialogButton.Close,
        }) == ContentDialogResult.Primary;

    /// Runs what a click started, and says what went wrong.
    public async void Run(Func<Task> work)
    {
        try { await work(); }
        catch (EngineException e) { await Tell("Operazione non riuscita", e.Message); }
        catch (Exception e)
        {
            Log.Write(e);
            await Tell("Operazione non riuscita", e.Message);
        }
    }

    /// "app", "terminal", or null if the user cancels.
    public async Task<string?> AskDestination()
    {
        var choices = new RadioButtons { ItemsSource = new List<string> { "In questa app", "Terminale" }, SelectedIndex = 0 };
        var dialog = new ContentDialog
        {
            Title = "Dove vuoi aprire le chat con Claude?", PrimaryButtonText = "Continua", CloseButtonText = "Annulla", DefaultButton = ContentDialogButton.Primary,
            Content = Ui.Column(12, Ui.Text("Puoi cambiare idea in qualsiasi momento nelle Impostazioni.", wrap: true), choices),
        };
        return await Show(dialog) == ContentDialogResult.Primary ? choices.SelectedIndex == 1 ? "terminal" : "app" : null;
    }
}
