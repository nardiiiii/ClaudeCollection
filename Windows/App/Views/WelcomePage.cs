using Microsoft.UI.Xaml.Controls;

namespace ClaudeCollection.Views;

/// The first screen, while no folder of projects is chosen.
sealed partial class WelcomePage : Grid
{
    public WelcomePage(MainWindow window)
    {
        var icon = new FontIcon { Glyph = Icons.NewFolder, FontSize = 48 };
        var choose = Ui.Button("Scegli cartelle…", () => window.Dialogs.Run(window.AddRoot), accent: true);
        Children.Add(Ui.Nothing(icon, "Benvenuto in ClaudeCollection",
            "Scegli una o più cartelle che contengono i tuoi progetti.\nVerranno cercati anche nelle sottocartelle.", choose));
    }
}
