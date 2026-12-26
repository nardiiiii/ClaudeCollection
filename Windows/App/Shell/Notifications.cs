using Microsoft.UI.Dispatching;
using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;

namespace ClaudeCollection.Shell;

/// Notifications of Windows for the chats that need the user.
sealed class Notifications
{
    /// One group for all the chats: a chat is found inside it by its tag.
    const string Group = "chats";

    DispatcherQueue? queue;
    bool available;

    /// The id of the clicked chat, always raised on the UI thread.
    public event Action<string>? Opened;

    public void Start(DispatcherQueue queue)
    {
        this.queue = queue;
        try
        {
            if (!AppNotificationManager.IsSupported()) return;
            // Subscribe first: a click on a notification must not arrive before there is a handler.
            AppNotificationManager.Default.NotificationInvoked += OnInvoked;
            AppNotificationManager.Default.Register();
            available = true;
        }
        catch (Exception e)
        {
            Log.Write(e);
        }
    }

    /// No text of the conversation: notifications are visible on a locked screen.
    public void Show(string chat, string project, string title, string kind)
    {
        var body = kind switch
        {
            "finished" => "Ha finito",
            "needsAnswer" => "Aspetta una tua risposta",
            "failed" => "Si è fermata per un errore",
            _ => null,
        };
        if (!available || body is null) return;
        try
        {
            // The same tag replaces the previous notification of that chat.
            var notification = new AppNotificationBuilder()
                .AddText(project)
                .AddText(title)
                .AddText(body)
                .AddArgument("chat", chat)
                .SetTag(chat)
                .SetGroup(Group)
                .BuildNotification();
            AppNotificationManager.Default.Show(notification);
        }
        catch (Exception e)
        {
            // An administrator gets no notifications: Windows refuses them here.
            Log.Write(e);
        }
    }

    /// A notice about the app itself. Without an argument a click opens nothing, so Opened gets "".
    public void Tell(string title, string text)
    {
        if (!available) return;
        try
        {
            var notification = new AppNotificationBuilder()
                .AddText(title)
                .AddText(text)
                .BuildNotification();
            AppNotificationManager.Default.Show(notification);
        }
        catch (Exception e)
        {
            Log.Write(e);
        }
    }

    public void Clear(string chat)
    {
        if (!available) return;
        _ = RemoveAsync(chat);
    }

    /// Windows refuses them, or they are not available at all.
    public bool IsBlocked
    {
        get
        {
            if (!available) return true;
            try
            {
                return AppNotificationManager.Default.Setting != AppNotificationSetting.Enabled;
            }
            catch (Exception e)
            {
                Log.Write(e);
                return true;
            }
        }
    }

    /// At exit nobody could answer a click, so the notifications go. Windows may not answer: after two seconds we stop waiting.
    public async Task Stop()
    {
        if (!available) return;
        available = false;
        try
        {
            var removal = Task.Run(async () =>
            {
                try { await AppNotificationManager.Default.RemoveAllAsync(); }
                catch (Exception e) { Log.Write(e); }
            });
            await Task.WhenAny(removal, Task.Delay(TimeSpan.FromSeconds(2)));
            AppNotificationManager.Default.Unregister();
        }
        catch (Exception e)
        {
            Log.Write(e);
        }
    }

    static async Task RemoveAsync(string chat)
    {
        try { await AppNotificationManager.Default.RemoveByTagAndGroupAsync(chat, Group); }
        catch (Exception e) { Log.Write(e); }
    }

    /// Arrives on a thread of Windows, not on the UI thread.
    void OnInvoked(AppNotificationManager sender, AppNotificationActivatedEventArgs args)
    {
        try
        {
            var chat = args.Arguments.TryGetValue("chat", out var id) ? id : "";
            queue?.TryEnqueue(() => Opened?.Invoke(chat));
        }
        catch (Exception e)
        {
            Log.Write(e);
        }
    }
}
