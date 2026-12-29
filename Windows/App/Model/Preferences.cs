using System.Text.Json;

namespace ClaudeCollection.Model;

/// A folder and the system it belongs to: "windows", or "wsl:<distribution>".
sealed record Place(string Environment, string Path)
{
    public const string Windows = "windows";
    public static Place Local(string path) => new(Windows, path);
}

/// Kept in %AppData%, because the folder of the app is replaced by updates.
sealed class Preferences
{
    public int Version { get; set; } = 1;
    public List<Place> Roots { get; set; } = [];
    public List<Place> Favorites { get; set; } = [];
    public List<Place> Collapsed { get; set; } = [];
    /// Empty until the user chooses: "app" or "terminal".
    public string Terminal { get; set; } = "";
    public string ExtraFlags { get; set; } = "";
    /// "recent" or "name".
    public string Sort { get; set; } = "recent";
    public bool Flat { get; set; }
    public bool ShowHiddenFiles { get; set; }
    /// Where the list of chats opens beside a chat: "popover" or "sidebar".
    public string ChatList { get; set; } = "popover";
    /// The page of the settings opened last.
    public string SettingsPage { get; set; } = "projects";
    public bool ShowsSidebar { get; set; } = true;
    public bool Notifications { get; set; } = true;
    /// Closing the window leaves the app in the notification area.
    public bool StaysInTray { get; set; } = true;
    /// The user has been told, once, where the app goes.
    public bool KnowsTray { get; set; }

    /// Only the keys the user changed, by action: see `Keys`. Empty for an action left without.
    public Dictionary<string, string> Shortcuts { get; set; } = [];

    /// Clawd over the message box. What he and his minis wear, and the saved looks, are text that only the page reads.
    public bool ShowsClawd { get; set; } = true;
    public string ClawdOutfit { get; set; } = "";
    public string ClawdFavorites { get; set; } = "";

    static readonly JsonSerializerOptions options = new() { WriteIndented = true, PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
    static string FilePath => Path.Combine(Log.Folder, "preferenze.json");

    public static Preferences Load()
    {
        try
        {
            return File.Exists(FilePath) ? JsonSerializer.Deserialize<Preferences>(File.ReadAllText(FilePath), options) ?? new() : new();
        }
        catch (JsonException e)
        {
            // Never deleted: it may be possible to recover something by hand.
            Log.Write(e);
            File.Move(FilePath, Path.Combine(Log.Folder, $"preferenze-illeggibili-{DateTime.Now:yyyyMMdd-HHmmss}.json"), true);
            return new();
        }
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Log.Folder);
            var temporary = FilePath + ".tmp";
            File.WriteAllText(temporary, JsonSerializer.Serialize(this, options));
            File.Move(temporary, FilePath, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Write(e); }
    }
}
