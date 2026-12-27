namespace ClaudeCollection.Views;

/// Pictures on the internet named by an answer. The page cannot reach the network: the app downloads each one, after a yes on a native control,
/// because its address can carry data out if Claude was tricked by something it read.
static class RemotePictures
{
    const int Largest = 20_000_000, KeptBytes = 100_000_000;
    static readonly HttpClient client = new(new SocketsHttpHandler { UseCookies = false, Credentials = null, MaxAutomaticRedirections = 5 })
    {
        Timeout = TimeSpan.FromSeconds(20), MaxResponseContentBufferSize = Largest,
    };
    static readonly Dictionary<string, (byte[] Data, string Type)> kept = [];

    static RemotePictures() => client.DefaultRequestHeaders.UserAgent.ParseAdd("ClaudeCollection");

    /// The name under which the page can ask for the picture. Null if it cannot be shown.
    public static async Task<string?> Download(Uri address)
    {
        try
        {
            var data = await client.GetByteArrayAsync(address);
            if (Type(data) is not { } type) return null;
            // The page asks again for those it no longer finds.
            if (kept.Values.Sum(p => (long)p.Data.Length) + data.Length > KeptBytes) kept.Clear();
            var name = Guid.NewGuid().ToString("N");
            kept[name] = (data, type);
            return name;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or InvalidOperationException) { return null; }
    }

    public static (byte[] Data, string Type)? Find(string name) => kept.TryGetValue(name, out var found) ? found : null;

    /// From the content, not from what the server declares. SVG is left out: it is a document, not only a picture.
    static string? Type(ReadOnlySpan<byte> d) =>
        d.StartsWith((ReadOnlySpan<byte>)[0x89, 0x50, 0x4E, 0x47]) ? "image/png"
        : d.StartsWith((ReadOnlySpan<byte>)[0xFF, 0xD8, 0xFF]) ? "image/jpeg"
        : d.StartsWith("GIF8"u8) ? "image/gif"
        : d.Length > 12 && d.StartsWith("RIFF"u8) && d[8..].StartsWith("WEBP"u8) ? "image/webp"
        : null;
}
