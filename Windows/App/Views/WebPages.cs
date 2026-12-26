using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;

namespace ClaudeCollection.Views;

/// The pages of the app, in the folder `Web`. They show what Claude writes, so none can reach the network or leave its address.
static class WebPages
{
    static Task<CoreWebView2Environment>? environment;

    /// One for all the pages: two on the same folder would have to be identical.
    public static Task<CoreWebView2Environment> Environment() => environment ??= CoreWebView2Environment.CreateWithOptionsAsync(
        "", Path.Combine(System.Environment.GetFolderPath(System.Environment.SpecialFolder.LocalApplicationData), "ClaudeCollection", "WebView2"),
        // No address outside the app can even be looked up: a last barrier under the rules of each page.
        new CoreWebView2EnvironmentOptions { AdditionalBrowserArguments = "--host-resolver-rules=\"MAP * ~NOTFOUND\"" }).AsTask();

    /// `other` may answer requests outside the folder; all the rest is refused. `mayFrame` tells what a frame of the page may show. `failed` runs when the page has crashed and is about to start again.
    public static void Open(CoreWebView2 core, string host, string name, Action<JsonObject> received, Action failed,
        Func<string, CoreWebView2WebResourceResponse?>? other = null, Func<string, bool>? mayFrame = null)
    {
        string origin = $"https://{host}/", page = origin + name;
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.AreHostObjectsAllowed = false;
        core.Settings.AreBrowserAcceleratorKeysEnabled = false;
        core.Settings.AreDefaultScriptDialogsEnabled = false;
        core.Settings.IsStatusBarEnabled = false;
        core.Settings.IsPasswordAutosaveEnabled = false;
        core.Settings.IsGeneralAutofillEnabled = false;
        core.SetVirtualHostNameToFolderMapping(host, Path.Combine(AppContext.BaseDirectory, "Web"), CoreWebView2HostResourceAccessKind.Deny);
        core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += (_, e) =>
        {
            if (e.Request.Uri.StartsWith(origin, StringComparison.Ordinal)) return;
            e.Response = other?.Invoke(e.Request.Uri) ?? core.Environment.CreateWebResourceResponse(null, 403, "Forbidden", "");
        };
        core.NavigationStarting += (_, e) => e.Cancel = e.Uri != page; // links must not replace the page
        core.FrameNavigationStarting += (_, e) => e.Cancel = mayFrame?.Invoke(e.Uri) != true;
        core.NewWindowRequested += (_, e) => e.Handled = true;
        core.DownloadStarting += (_, e) => e.Cancel = true;
        core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
        core.WebMessageReceived += (_, e) => { if (e.Source == page && JsonNode.Parse(e.WebMessageAsJson) is JsonObject message) received(message); };
        core.ProcessFailed += (_, e) =>
        {
            Log.Write($"Pagina {name}: {e.ProcessFailedKind}");
            if (e.ProcessFailedKind != CoreWebView2ProcessFailedKind.RenderProcessExited) return;
            failed();
            core.Reload();
        };
        core.Navigate(page);
    }

    public static void Send(this CoreWebView2 core, string type, params (string Name, JsonNode? Value)[] values)
    {
        var message = new JsonObject { ["type"] = type };
        foreach (var (name, value) in values) message[name] = value?.DeepClone();
        core.PostWebMessageAsJson(message.ToJsonString());
    }
}
