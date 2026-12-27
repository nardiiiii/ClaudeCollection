using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Windows.Storage.Pickers;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace ClaudeCollection.Views;

/// Files linked to a message: a small picture, or icon and name. They are only shown: a file can be a program.
static class Attachments
{
    static readonly HashSet<string> pictures = new(StringComparer.OrdinalIgnoreCase) { ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".tif", ".tiff" };

    static bool IsPicture(string path) => pictures.Contains(Path.GetExtension(path)) && File.Exists(path);

    public static FrameworkElement Show(MainWindow window, string path, Action remove)
    {
        var exists = File.Exists(path) || Directory.Exists(path);
        var name = Path.GetFileName(path.TrimEnd('\\'));
        FrameworkElement content;
        if (IsPicture(path))
        {
            content = new Border { Width = 72, Height = 48, CornerRadius = new CornerRadius(8), Background = new ImageBrush { ImageSource = Load(path, 96), Stretch = Stretch.UniformToFill } };
        }
        else
        {
            var label = Ui.Text(name, 13);
            label.MaxWidth = 150;
            content = new Border
            {
                Height = 48, CornerRadius = new CornerRadius(8), Background = Ui.Tint(32), Padding = new Thickness(10, 0, 26, 0), Opacity = exists ? 1 : 0.5,
                Child = Ui.Row(8, Ui.Icon(Directory.Exists(path) ? Icons.Folder : Icons.File, 20), label),
            };
        }
        var button = new Button { Content = content, Padding = new Thickness(0), BorderThickness = new Thickness(0), CornerRadius = new CornerRadius(8), IsEnabled = exists };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, $"Allegato: {name}");
        button.Click += (_, _) => window.Dialogs.Run(() => Preview(window, path));
        if (exists) button.ContextFlyout = Menu(window, path);
        var close = Ui.IconButton(Icons.Close, "Togli l'allegato", remove, 8);
        close.MinWidth = close.MinHeight = 18;
        close.Padding = new Thickness(4);
        close.CornerRadius = new CornerRadius(9);
        close.Margin = new Thickness(3);
        close.Background = new SolidColorBrush(Windows.UI.Color.FromArgb(150, 0, 0, 0));
        close.Foreground = new SolidColorBrush(Microsoft.UI.Colors.White);
        close.HorizontalAlignment = HorizontalAlignment.Right;
        close.VerticalAlignment = VerticalAlignment.Top;
        var all = new Grid();
        all.Children.Add(button);
        all.Children.Add(close);
        ToolTipService.SetToolTip(button, exists ? path : $"{path}\nIl file non esiste più");
        return all;
    }

    static BitmapImage Load(string path, int height)
    {
        var picture = new BitmapImage { DecodePixelHeight = height, DecodePixelType = DecodePixelType.Logical };
        // Through a stream, so that the file is not held.
        _ = Fill();
        return picture;
        async Task Fill()
        {
            try
            {
                using var data = new MemoryStream(await File.ReadAllBytesAsync(path));
                await picture.SetSourceAsync(data.AsRandomAccessStream());
            }
            catch (Exception e) { Log.Write(e.GetType().Name); } // the frame stays empty
        }
    }

    public static MenuFlyout Menu(MainWindow window, string path)
    {
        var menu = new MenuFlyout();
        if (IsPicture(path)) menu.Items.Add(Ui.Item("Anteprima", () => window.Dialogs.Run(() => Preview(window, path)), Icons.Show));
        menu.Items.Add(Ui.Item("Copia", () => window.Dialogs.Run(() => Copy(path)), Icons.Copy));
        if (File.Exists(path)) menu.Items.Add(Ui.Item("Salva una copia…", () => window.Dialogs.Run(() => SaveCopy(window, path))));
        menu.Items.Add(Ui.Item("Mostra in Esplora file", () => Ui.Reveal(path), Icons.Folder));
        return menu;
    }

    /// A picture opens here; anything else is only shown in its folder.
    public static async Task Preview(MainWindow window, string path)
    {
        if (!IsPicture(path)) { Ui.Reveal(path); return; }
        var source = Load(path, 0);
        // Never larger than the picture itself.
        var picture = new Image { Source = source, Stretch = Stretch.Uniform, MaxHeight = 560 };
        picture.ImageOpened += (_, _) =>
        {
            if (source is not Microsoft.UI.Xaml.Media.Imaging.BitmapImage { PixelWidth: > 0 } bitmap) return;
            picture.MaxWidth = bitmap.PixelWidth;
            picture.MaxHeight = Math.Min(560, bitmap.PixelHeight);
        };
        var dialog = new ContentDialog { Title = Path.GetFileName(path), Content = picture, CloseButtonText = "Chiudi" };
        dialog.Resources["ContentDialogMaxWidth"] = 1000.0;
        await window.Dialogs.Show(dialog);
    }

    static async Task Copy(string path)
    {
        IStorageItem item = Directory.Exists(path) ? await StorageFolder.GetFolderFromPathAsync(path) : await StorageFile.GetFileFromPathAsync(path);
        var package = new DataPackage();
        package.SetStorageItems([item]);
        if (IsPicture(path)) package.SetBitmap(Windows.Storage.Streams.RandomAccessStreamReference.CreateFromFile((StorageFile)item));
        Clipboard.SetContent(package);
    }

    static async Task SaveCopy(MainWindow window, string path)
    {
        var extension = Path.GetExtension(path);
        var picker = new FileSavePicker(window.AppWindow.Id) { SuggestedFileName = Path.GetFileNameWithoutExtension(path) };
        picker.FileTypeChoices.Add("File", [extension == "" ? ".txt" : extension]);
        // The picker has already asked before replacing a file.
        if (await picker.PickSaveFileAsync() is { } chosen && !Model.Store.Same(chosen.Path, path)) File.Copy(path, chosen.Path, true);
    }
}
