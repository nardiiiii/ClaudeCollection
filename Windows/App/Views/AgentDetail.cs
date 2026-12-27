using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClaudeCollection.Views;

/// The conversation of an agent, which goes on while it works.
sealed class AgentDetail(MainWindow window, string chat, string item)
{
    public async Task Show()
    {
        var room = window.Content.XamlRoot?.Size ?? new Windows.Foundation.Size(900, 740);
        var status = Ui.Text("", 12, secondary: true);
        var working = new ProgressRing { Width = 14, Height = 14, MinWidth = 14, MinHeight = 14, IsActive = false };
        var title = Ui.Text("Agente", 18, bold: true);
        title.MaxWidth = 640;
        var page = new Messages(window, chat, item, found =>
        {
            title.Text = found.Text("title");
            status.Text = $"{found.Text("type")} · {found.Text("status")}";
            working.IsActive = found.Text("outcome") == "running";
        }) { Width = Math.Clamp(room.Width - 120, 320, 680), Height = Math.Clamp(room.Height - 220, 200, 520) };
        var dialog = new ContentDialog { Title = Ui.Column(2, title, Ui.Row(8, working, status)), CloseButtonText = "Chiudi", Content = page };
        dialog.Resources["ContentDialogMaxWidth"] = 760.0;
        dialog.Resources["ContentDialogTopOverlay"] = Ui.Tint(0); // the page has the colour under it
        var timer = window.DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(1);
        timer.Tick += (_, _) => page.Refresh();
        timer.Start();
        try { await window.Dialogs.Show(dialog); }
        finally
        {
            timer.Stop();
            page.CloseWebPage();
        }
    }

    sealed partial class Messages(MainWindow window, string chat, string item, Action<JsonObject> changed) : MessagePage(window)
    {
        readonly Dictionary<string, string> shown = [];
        List<string> order = [];
        string outcome = "";
        double? size;
        int minimum = 80;
        bool hasSnapshot, isAsking, isOver;

        protected override string Folder => store.Chats.GetValueOrDefault(chat)?.Path ?? "";

        protected override void Started()
        {
            hasSnapshot = isOver = false;
            size = null;
            Refresh();
        }

        public async void Refresh()
        {
            if (!IsReady || isAsking || isOver) return;
            isAsking = true;
            try
            {
                var asked = minimum;
                var found = await store.Ask(chat, "chat.agent", new() { ["item"] = item, ["minimum"] = asked, ["size"] = size });
                changed(found);
                var hasEnded = outcome == "running" && found.Text("outcome") != "running";
                outcome = found.Text("outcome");
                if (!found.Flag("unchanged")) Draw(found);
                // Once more after the end, because what was left open in the file now reads as interrupted.
                size = hasEnded || asked != minimum ? null : found["size"] is null ? size : found.Number("size");
                isOver = outcome != "running" && !hasEnded && asked == minimum;
            }
            catch (EngineException e) { isOver = true; Log.Write("Agente: " + e.Code); } // the chat closed: what is on screen stays
            finally { isAsking = false; }
        }

        /// Only what changed, so that who is reading does not lose the place.
        void Draw(JsonObject found)
        {
            var items = found.List("items").ToList();
            Remember(items);
            var fields = new JsonObject
            {
                ["hasOlder"] = found.Flag("hasMore"), ["latestChecklist"] = found["latestChecklist"]?.DeepClone(), ["emptyText"] = "",
                ["isBusy"] = found.Text("outcome") == "running",
            };
            var now = items.ToDictionary(i => i.Text("id"), i => i.ToJsonString());
            var ids = items.Select(i => i.Text("id")).ToList();
            if (!hasSnapshot) Send("snapshot", ("fields", fields), ("items", found["items"]));
            else
            {
                Send("fields", ("fields", fields));
                var set = new JsonArray(items.Where(i => shown.GetValueOrDefault(i.Text("id")) != now[i.Text("id")]).Select(i => i.DeepClone()).ToArray());
                var removed = shown.Keys.Where(id => !now.ContainsKey(id)).Array();
                if (set.Count > 0 || removed.Count > 0 || !ids.SequenceEqual(order)) Send("items", ("set", set), ("removed", removed), ("order", ids.Array()));
            }
            hasSnapshot = true;
            order = ids;
            shown.Clear();
            foreach (var (id, text) in now) shown[id] = text;
        }

        protected override void Asked(JsonObject m)
        {
            if (m.Text("type") == "escape") window.Dialogs.Dismiss();
            if (m.Text("type") != "loadOlder") return;
            minimum += 200;
            size = null;
            isOver = false;
            Refresh();
        }
    }
}
