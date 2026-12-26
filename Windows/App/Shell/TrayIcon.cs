using System.ComponentModel;
using System.Runtime.InteropServices;

namespace ClaudeCollection.Shell;

/// A row of the menu.
sealed record TrayItem(string Text, Action? Click = null, IReadOnlyList<TrayItem>? Children = null, bool IsEnabled = true)
{
    public static readonly TrayItem Separator = new("");
}

/// The icon in the notification area and its menu. Everything runs on the UI thread.
sealed class TrayIcon : IDisposable
{
    const uint CallbackMessage = 0x8001; // WM_APP + 1
    const uint NimAdd = 0, NimModify = 1, NimDelete = 2, NimSetVersion = 4;
    const uint NifMessage = 0x1, NifIcon = 0x2, NifTip = 0x4, NifShowTip = 0x80;
    const uint Version4 = 4;
    const uint WmNull = 0, WmContextMenu = 0x7B, WmDpiChanged = 0x2E0;
    const uint NinSelect = 0x400, NinKeySelect = 0x401; // WM_USER + 0 and + 1
    const uint MfString = 0, MfGrayed = 1, MfPopup = 0x10, MfSeparator = 0x800;
    const uint TpmRightButton = 0x2, TpmNonNotify = 0x80, TpmReturnCmd = 0x100;
    const uint ImageIcon = 1, LrLoadFromFile = 0x10;
    const int SmCxSmIcon = 49, IdiApplication = 32512;
    const int MaxTip = 127;
    const string ClassName = "ClaudeCollection.TrayIcon"; // Windows/SmokeTest/run.ps1 looks for it
    const uint WsExToolWindow = 0x80;

    readonly string iconPath;
    readonly string tip;
    readonly nint instance;
    readonly WindowProc proc; // kept in a field: the native side calls it for as long as the window lives
    readonly uint taskbarCreated;
    nint window;
    nint icon;
    bool ownsIcon, added, registered, disposed, menuOpen;
    long lastSelect;

    /// Left click, double click (once), Enter or Space on the icon.
    public event Action? Opened;

    /// Asked each time the menu opens.
    public Func<Task<IReadOnlyList<TrayItem>>>? Items;

    public TrayIcon(string iconPath, string tip)
    {
        this.iconPath = iconPath;
        this.tip = tip.Length > MaxTip ? tip[..MaxTip] : tip;
        instance = GetModuleHandleW(null);
        proc = Proc;
        taskbarCreated = RegisterWindowMessageW("TaskbarCreated");
        try
        {
            CreateWindow();
            icon = LoadIcon(GetDpiForWindow(window));
            Add();
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (added)
        {
            var data = Data();
            Shell_NotifyIconW(NimDelete, ref data);
            added = false;
        }
        if (window != 0) DestroyWindow(window);
        window = 0;
        if (registered) UnregisterClassW(ClassName, instance);
        registered = false;
        if (ownsIcon && icon != 0) DestroyIcon(icon);
        icon = 0;
        ownsIcon = false;
    }

    void CreateWindow()
    {
        var windowClass = new WindowClass
        {
            Size = (uint)Marshal.SizeOf<WindowClass>(),
            WndProc = Marshal.GetFunctionPointerForDelegate(proc),
            Instance = instance,
            ClassName = TrayIcon.ClassName,
        };
        if (RegisterClassExW(ref windowClass) == 0) throw new Win32Exception();
        registered = true;
        // Not message-only: those windows do not receive broadcasts such as TaskbarCreated.
        window = CreateWindowExW(WsExToolWindow, ClassName, "", 0, 0, 0, 0, 0, 0, 0, instance, 0);
        if (window == 0) throw new Win32Exception();
    }

    /// The file's icon at the size of the small icon for this DPI. Without the file, the standard application icon.
    nint LoadIcon(uint dpi)
    {
        var size = GetSystemMetricsForDpi(SmCxSmIcon, dpi);
        if (File.Exists(iconPath))
        {
            var loaded = LoadImageW(0, iconPath, ImageIcon, size, size, LrLoadFromFile);
            if (loaded != 0)
            {
                ownsIcon = true;
                return loaded;
            }
        }
        ownsIcon = false;
        return LoadIconW(0, IdiApplication); // shared: must not be destroyed
    }

    void ReplaceIcon(uint dpi)
    {
        var old = icon;
        var wasOwned = ownsIcon;
        icon = LoadIcon(dpi);
        Modify();
        if (wasOwned) DestroyIcon(old);
    }

    void Add()
    {
        var data = Data();
        added = Shell_NotifyIconW(NimAdd, ref data);
        if (!added)
        {
            Log.Write("Icona non aggiunta all'area di notifica");
            return;
        }
        data.Version = Version4;
        Shell_NotifyIconW(NimSetVersion, ref data);
    }

    void Modify()
    {
        var data = Data();
        Shell_NotifyIconW(NimModify, ref data);
    }

    NotifyIconData Data() => new()
    {
        Size = (uint)Marshal.SizeOf<NotifyIconData>(),
        Window = window,
        Id = 1,
        Flags = NifMessage | NifIcon | NifTip | NifShowTip,
        Message = CallbackMessage,
        Icon = icon,
        Tip = tip,
        Info = "",
        InfoTitle = "",
    };

    nint Proc(nint hwnd, uint message, nint wParam, nint lParam)
    {
        try
        {
            if (disposed) return DefWindowProcW(hwnd, message, wParam, lParam);
            if (message == CallbackMessage)
            {
                OnEvent(wParam, lParam);
                return 0;
            }
            // Explorer restarted and took the icon with it.
            if (message == taskbarCreated)
            {
                Add();
                return 0;
            }
            if (message == WmDpiChanged)
            {
                ReplaceIcon(GetDpiForWindow(hwnd));
                return 0;
            }
        }
        catch (Exception e)
        {
            Log.Write(e);
        }
        return DefWindowProcW(hwnd, message, wParam, lParam);
    }

    void OnEvent(nint wParam, nint lParam)
    {
        // Version 4: the event is in the low word; the icon id in the high word is always ours.
        var anchor = wParam.ToInt64();
        switch ((uint)(lParam.ToInt64() & 0xFFFF))
        {
            case WmContextMenu:
                _ = ShowMenuAsync((short)(anchor & 0xFFFF), (short)((anchor >> 16) & 0xFFFF));
                break;
            case NinSelect:
            {
                // The shell sends one select per click, so a double click would open twice.
                var now = Environment.TickCount64;
                if (now - lastSelect < GetDoubleClickTime()) break;
                lastSelect = now;
                Opened?.Invoke();
                break;
            }
            case NinKeySelect:
                Opened?.Invoke();
                break;
        }
    }

    /// The menu is built after `Items` answers, so this runs as a task on the UI thread.
    async Task ShowMenuAsync(int x, int y)
    {
        if (menuOpen) return;
        menuOpen = true;
        try
        {
            IReadOnlyList<TrayItem> items = Items is null ? [] : await Items();
            if (items.Count == 0) return;

            var clicks = new List<Action?>();
            Action? chosen = null;
            var menu = CreatePopupMenu();
            try
            {
                Append(menu, items, clicks);
                // Without this the menu does not close when the user clicks elsewhere.
                SetForegroundWindow(window);
                var command = TrackPopupMenuEx(menu, TpmReturnCmd | TpmNonNotify | TpmRightButton, x, y, window, 0);
                PostMessageW(window, WmNull, 0, 0);
                if (command > 0 && command <= clicks.Count) chosen = clicks[command - 1];
            }
            finally
            {
                // Destroys the submenus too.
                DestroyMenu(menu);
            }
            // After the menu is gone: the action may show a window of its own.
            chosen?.Invoke();
        }
        catch (Exception e)
        {
            Log.Write(e);
        }
        finally
        {
            menuOpen = false;
        }
    }

    /// Command ids are the position in `clicks` plus one; 0 means no choice.
    static void Append(nint menu, IReadOnlyList<TrayItem> items, List<Action?> clicks)
    {
        foreach (var item in items)
        {
            if (ReferenceEquals(item, TrayItem.Separator))
            {
                AppendMenuW(menu, MfSeparator, 0, null);
                continue;
            }
            var state = item.IsEnabled ? MfString : MfGrayed;
            if (item.Children is { Count: > 0 } children)
            {
                var submenu = CreatePopupMenu();
                Append(submenu, children, clicks);
                AppendMenuW(menu, MfPopup | state, submenu, MenuText(item.Text));
            }
            else
            {
                clicks.Add(item.Click);
                AppendMenuW(menu, MfString | state, clicks.Count, MenuText(item.Text));
            }
        }
    }

    /// '&' would underline the next letter, and a line break would split the row.
    static string MenuText(string text) =>
        text.Replace("&", "&&").Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' ');

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct NotifyIconData
    {
        public uint Size;
        public nint Window;
        public uint Id;
        public uint Flags;
        public uint Message;
        public nint Icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Tip;
        public uint State, StateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Info;
        public uint Version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string InfoTitle;
        public uint InfoFlags;
        public Guid ItemGuid;
        public nint BalloonIcon;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WindowClass
    {
        public uint Size;
        public uint Style;
        public nint WndProc;
        public int ClsExtra, WndExtra;
        public nint Instance, Icon, Cursor, Background;
        public string? MenuName;
        public string ClassName;
        public nint SmallIcon;
    }

    delegate nint WindowProc(nint hwnd, uint message, nint wParam, nint lParam);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern bool Shell_NotifyIconW(uint message, ref NotifyIconData data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessageW(string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern ushort RegisterClassExW(ref WindowClass windowClass);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool UnregisterClassW(string name, nint instance);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern nint CreateWindowExW(uint exStyle, string className, string name, uint style, int x, int y, int width, int height,
        nint parent, nint menu, nint instance, nint param);
    [DllImport("user32.dll")] static extern bool DestroyWindow(nint window);
    [DllImport("user32.dll")] static extern nint DefWindowProcW(nint window, uint message, nint wParam, nint lParam);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern nint GetModuleHandleW(string? name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern nint LoadImageW(nint instance, string name, uint type, int width, int height, uint load);
    [DllImport("user32.dll")] static extern nint LoadIconW(nint instance, nint name);
    [DllImport("user32.dll")] static extern bool DestroyIcon(nint icon);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(nint window);
    [DllImport("user32.dll")] static extern int GetSystemMetricsForDpi(int index, uint dpi);
    [DllImport("user32.dll")] static extern uint GetDoubleClickTime();
    [DllImport("user32.dll")] static extern nint CreatePopupMenu();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool AppendMenuW(nint menu, uint flags, nint id, string? text);
    [DllImport("user32.dll")] static extern int TrackPopupMenuEx(nint menu, uint flags, int x, int y, nint window, nint parameters);
    [DllImport("user32.dll")] static extern bool DestroyMenu(nint menu);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(nint window);
    [DllImport("user32.dll")] static extern bool PostMessageW(nint window, uint message, nint wParam, nint lParam);
}
