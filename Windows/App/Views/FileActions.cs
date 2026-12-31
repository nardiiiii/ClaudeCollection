using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using ClaudeCollection.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.ApplicationModel.DataTransfer;

namespace ClaudeCollection.Views;

/// A file or folder of a project, as the engine lists it.
sealed record FileItem(string Path, string Name, bool IsDirectory, double? Size, double? Date)
{
    public static FileItem From(JsonObject o) =>
        new(o.Text("path"), o.Text("name"), o.Flag("isDirectory"), FileActions.Optional(o, "size"), FileActions.Optional(o, "date"));

    public static FileItem Folder(string path) =>
        new(path, new DirectoryInfo(path).Name, true, null, new DateTimeOffset(Directory.GetLastWriteTimeUtc(path)).ToUnixTimeMilliseconds());
}

/// What can be done with files, for the File view and the menu of the sidebar. Who calls brings its own list up to date.
sealed class FileActions(MainWindow window)
{
    static readonly HashSet<string> ImageTypes = new(StringComparer.OrdinalIgnoreCase) { ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp" };

    readonly Store store = window.Store;

    public static void Open(string path) => Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });

    /// Shows a file; of a folder, its details.
    public async Task Preview(FileItem item)
    {
        var dialog = new ContentDialog
        {
            Title = item.Name, CloseButtonText = "Chiudi", DefaultButton = ContentDialogButton.Close,
            Content = new ProgressRing { IsActive = true, Width = 32, Height = 32 },
        };
        var shown = window.Dialogs.Show(dialog);
        dialog.Content = await PreviewContent(item);
        await shown;
    }

    /// Images are shown; text is read from its first 200 KB; anything else, or a file with a zero byte near its start, gets only its details.
    async Task<UIElement> PreviewContent(FileItem item)
    {
        if (item.IsDirectory) return Details(item);
        try
        {
            if (ImageTypes.Contains(Path.GetExtension(item.Path)))
                return new Image { Source = new BitmapImage(new Uri(item.Path)), MaxWidth = 720, MaxHeight = 480, Stretch = Stretch.Uniform };
            var (head, truncated) = await Task.Run(() => ReadHead(item.Path));
            if (Array.IndexOf(head, (byte)0, 0, Math.Min(head.Length, 8000)) >= 0) return Details(item);
            var text = Encoding.UTF8.GetString(head);
            if (truncated) text += "\n\n… (mostrati i primi 200 KB)";
            return new ScrollViewer
            {
                MaxHeight = 480,
                Content = new TextBlock { Text = text, FontFamily = new FontFamily("Consolas"), IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap },
            };
        }
        catch (Exception e)
        {
            // The dialog must still close, or no other dialog can open.
            Log.Write(e);
            return Ui.Text($"Impossibile leggere il file: {e.Message}", secondary: true, wrap: true);
        }
    }

    static (byte[] Head, bool Truncated) ReadHead(string path)
    {
        using var stream = File.OpenRead(path);
        var buffer = new byte[200 * 1024];
        var read = stream.ReadAtLeast(buffer, buffer.Length, throwOnEndOfStream: false);
        return (buffer[..read], stream.Length > read);
    }

    static UIElement Details(FileItem item) => Ui.Column(6,
        Ui.Text(item.Name, 14, bold: true, wrap: true),
        Ui.Text($"Dimensione: {(item.Size is { } size && !item.IsDirectory ? FormatSize(size) : "—")}", secondary: true),
        Ui.Text($"Modificato: {(item.Date is { } date ? FormatDate(date) : "—")}", secondary: true));

    /// Asks for the name. The new path, or null if nothing changed.
    public async Task<string?> Rename(FileItem item, string note = "")
    {
        var box = new TextBox { Text = item.Name, MinWidth = 320 };
        var content = Ui.Column(8, Ui.Text($"Inserisci un nuovo nome per “{item.Name}”.", wrap: true), box);
        if (note != "") content.Children.Add(Ui.Text(note, 12, secondary: true, wrap: true));
        box.Loaded += (_, _) =>
        {
            // The extension is left out of the selection, so only the name changes.
            var dot = item.IsDirectory ? -1 : item.Name.LastIndexOf('.');
            box.Focus(FocusState.Programmatic);
            box.Select(0, dot > 0 ? dot : item.Name.Length);
        };
        var dialog = new ContentDialog
        {
            Title = "Rinomina", PrimaryButtonText = "Rinomina", CloseButtonText = "Annulla",
            DefaultButton = ContentDialogButton.Primary, Content = content,
        };
        if (await window.Dialogs.Show(dialog) != ContentDialogResult.Primary) return null;
        var name = box.Text.Trim();
        if (name == "" || name == item.Name) return null;
        var renamed = await window.Releasing(item.Path, () => store.Engine.Ask("files.rename", new JsonObject { ["path"] = item.Path, ["name"] = name }));
        return renamed.Text("path");
    }

    /// The path of the new item, which the user has still to name.
    public async Task<string> Create(bool isFolder, string parent) =>
        (await store.Engine.Ask(isFolder ? "files.newFolder" : "files.newFile", new JsonObject { ["folder"] = parent })).Text("path");

    public async Task Paste(string folder)
    {
        var content = Clipboard.GetContent();
        if (!content.Contains(StandardDataFormats.StorageItems)) return;
        await Send("files.copy", (await content.GetStorageItemsAsync()).Select(i => i.Path), folder);
    }

    public async Task Duplicate(IEnumerable<string> paths)
    {
        foreach (var group in paths.GroupBy(p => Path.GetDirectoryName(p) ?? "").ToList()) await Send("files.copy", group, group.Key);
    }

    /// Shows Windows' own question when an item cannot go to the bin; false if the user stopped it.
    public bool Trash(IEnumerable<string> paths) => RecycleBin.Move(WinRT.Interop.WindowNative.GetWindowHandle(window), paths);

    public async Task Send(string method, IEnumerable<string> paths, string folder)
    {
        var items = paths.ToList();
        if (items.Count == 0) return;
        await store.Engine.Ask(method, new JsonObject { ["paths"] = items.Array(), ["folder"] = folder });
    }

    public static async Task Copy(IEnumerable<string> paths)
    {
        var package = new DataPackage { RequestedOperation = DataPackageOperation.Copy };
        package.SetStorageItems(await ToStorageItems(paths));
        Clipboard.SetContent(package);
    }

    public static bool ClipboardHasFiles() => Clipboard.GetContent().Contains(StandardDataFormats.StorageItems);

    public static async Task<List<Windows.Storage.IStorageItem>> ToStorageItems(IEnumerable<string> paths)
    {
        var items = new List<Windows.Storage.IStorageItem>();
        foreach (var path in paths)
        {
            if (Directory.Exists(path)) items.Add(await Windows.Storage.StorageFolder.GetFolderFromPathAsync(path));
            else items.Add(await Windows.Storage.StorageFile.GetFileFromPathAsync(path));
        }
        return items;
    }

    /// Path comparisons ignore case and end with a separator, so "C:\ab" is not inside "C:\a".
    public static bool Within(string folder, string path) => WithSeparator(path).StartsWith(WithSeparator(folder), StringComparison.OrdinalIgnoreCase);

    public static bool SameFolder(string a, string b) => string.Equals(WithSeparator(a), WithSeparator(b), StringComparison.OrdinalIgnoreCase);

    static string WithSeparator(string path) => path.TrimEnd('\\') + '\\';

    // Formats

    public static double? Optional(JsonObject o, string name) => o[name] is JsonValue v && v.TryGetValue(out double d) ? d : null;

    /// As ByteCountFormatter ".file" on the Mac: decimal units up to TB, one decimal at most, in the language of the system.
    public static string FormatSize(double bytes)
    {
        if (bytes == 0) return "Zero KB";
        if (bytes < 1000) return $"{bytes:0} byte";
        // The same decimals as the Mac: none for KB, one for MB, two from GB up.
        (string Name, string Format)[] units = [("KB", "0"), ("MB", "0.#"), ("GB", "0.##"), ("TB", "0.##")];
        var value = bytes / 1000;
        var unit = 0;
        // What would be rounded to 1000 moves to the next unit.
        while (unit < units.Length - 1 && Math.Round(value, unit, MidpointRounding.AwayFromZero) >= 1000)
        {
            value /= 1000;
            unit++;
        }
        return $"{value.ToString(units[unit].Format, CultureInfo.CurrentCulture)} {units[unit].Name}";
    }

    /// "27 dic 2026, 02:07": the date and the short time, as the Mac.
    public static string FormatDate(double milliseconds) =>
        DateTimeOffset.FromUnixTimeMilliseconds((long)milliseconds).LocalDateTime.ToString("d MMM yyyy, HH:mm", CultureInfo.CurrentCulture);
}
