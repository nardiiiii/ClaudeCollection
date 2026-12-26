using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.Web.WebView2.Core;

namespace ClaudeCollection.Views;

/// Draws Mermaid in a page of its own, never shown and at another address: a diagram that takes too long must not stop the conversation.
sealed class DiagramRenderer(MainWindow window)
{
    static readonly TimeSpan longest = TimeSpan.FromSeconds(10);

    readonly SemaphoreSlim one = new(1);
    CoreWebView2Controller? page;
    TaskCompletionSource? ready;
    TaskCompletionSource<string?>? drawing;
    int last;
    bool isClosed;

    /// The drawing as SVG, or null if it cannot be made. The caller may only show it as a picture.
    public async Task<string?> Draw(string source, bool dark)
    {
        await one.WaitAsync();
        try
        {
            if (isClosed) return null;
            var core = await Page();
            drawing = new();
            core.Send("draw", ("key", (++last).ToString()), ("source", source), ("dark", dark));
            return await drawing.Task.WaitAsync(longest);
        }
        catch (Exception e)
        {
            // Without the source, which belongs to the conversation.
            Log.Write("Diagramma non disegnato: " + e.GetType().Name);
            Discard();
            return null;
        }
        finally { one.Release(); }
    }

    async Task<CoreWebView2> Page()
    {
        if (page is { } open) return open.CoreWebView2;
        var environment = await WebPages.Environment();
        var owner = CoreWebView2ControllerWindowReference.CreateFromWindowHandle((ulong)WinRT.Interop.WindowNative.GetWindowHandle(window));
        var made = await environment.CreateCoreWebView2ControllerAsync(owner);
        if (isClosed) { made.Close(); throw new OperationCanceledException(); }
        page = made;
        made.IsVisible = false;
        made.Bounds = new Windows.Foundation.Rect(0, 0, 1200, 900); // the text is measured on a page with a size
        ready = new();
        WebPages.Open(made.CoreWebView2, "draw.local", "diagram.html", Received, () => drawing?.TrySetResult(null));
        await ready.Task.WaitAsync(longest);
        return made.CoreWebView2;
    }

    void Received(JsonObject m)
    {
        if (m.Text("type") == "ready") ready?.TrySetResult();
        else if (m.Text("type") == "drawing" && m.Text("key") == last.ToString()) drawing?.TrySetResult(m.Text("svg") is { Length: > 0 } svg ? svg : null);
    }

    void Discard()
    {
        page?.Close();
        page = null;
    }

    public void Close()
    {
        isClosed = true;
        Discard();
    }
}
