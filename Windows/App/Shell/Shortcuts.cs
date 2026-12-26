using ClaudeCollection.Views;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using Windows.System;
using Windows.UI.Core;

namespace ClaudeCollection.Shell;

/// The keys of the app. They belong to the window and, through `Press`, to the page of the messages; the terminal keeps every key for Claude Code.
sealed class Shortcuts
{
    const VirtualKeyModifiers None = VirtualKeyModifiers.None, Ctrl = VirtualKeyModifiers.Control, CtrlShift = Ctrl | VirtualKeyModifiers.Shift;
    const VirtualKey Comma = (VirtualKey)188;

    readonly List<(VirtualKey Key, VirtualKeyModifiers Modifiers, Func<bool> Runs)> all = [];
    readonly MainWindow window;

    public Shortcuts(MainWindow window, UIElement root)
    {
        this.window = window;
        var store = window.Store;
        Add(VirtualKey.F5, None, store.Reload);
        Add(VirtualKey.R, Ctrl, store.Reload);
        Add(VirtualKey.N, CtrlShift, window.NewProject);
        Add(Comma, Ctrl, window.ShowSettings);
        Add(VirtualKey.F, Ctrl, () => { window.FocusSearch(); return Task.CompletedTask; });
        AddForProject(VirtualKey.N, Ctrl, path => window.Launch(path));
        AddForProject(VirtualKey.D, Ctrl, path => store.Toggle(store.Preferences.Favorites, path));
        AddForProject(VirtualKey.R, CtrlShift, path => { Ui.Reveal(path); return Task.CompletedTask; });
        // The same keys as "Copy as path" in File Explorer.
        AddForProject(VirtualKey.C, CtrlShift, path => { Ui.Copy(path); return Task.CompletedTask; });
        AddForProject(VirtualKey.Number1, Ctrl, _ => window.Go(0));
        AddForProject(VirtualKey.Number2, Ctrl, _ => window.Go(1));
        AddForProject(VirtualKey.Number3, Ctrl, _ => window.Go(2));
        // With a chat on screen these keys belong to its messages.
        Add(VirtualKey.Enter, Ctrl, () => window.ContinueLast(store.Selected!), () => store.Selected != null && !(window.ShowsChats && store.VisibleChat != null));

        foreach (var (key, modifiers, runs) in all.Where(s => s.Key != Comma))
        {
            var accelerator = new KeyboardAccelerator { Key = key, Modifiers = modifiers };
            accelerator.Invoked += (_, e) => e.Handled = runs();
            root.KeyboardAccelerators.Add(accelerator);
        }
        // Accelerators know only the keys that have a name in VirtualKey, and the comma has none.
        root.AddHandler(UIElement.KeyDownEvent, new KeyEventHandler((_, e) =>
        {
            if (e.Key == Comma) Press((int)Comma, IsDown(VirtualKey.Control), IsDown(VirtualKey.Shift));
        }), true);
        // Otherwise the whole window would have a tooltip with the keys.
        root.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
    }

    static bool IsDown(VirtualKey key) => InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    void AddForProject(VirtualKey key, VirtualKeyModifiers modifiers, Func<string, Task> action) =>
        Add(key, modifiers, () => action(window.Store.Selected!), () => window.Store.Selected != null);

    void Add(VirtualKey key, VirtualKeyModifiers modifiers, Func<Task> action, Func<bool>? isAvailable = null) => all.Add((key, modifiers, () =>
    {
        if (window.Dialogs.IsOpen || isAvailable?.Invoke() == false) return false;
        window.Dialogs.Run(action);
        return true;
    }));

    /// A key pressed in the page of the messages, which Windows does not pass on.
    public void Press(int code, bool isControl, bool isShift)
    {
        var modifiers = (isControl ? Ctrl : None) | (isShift ? VirtualKeyModifiers.Shift : None);
        foreach (var shortcut in all) if ((int)shortcut.Key == code && shortcut.Modifiers == modifiers) { shortcut.Runs(); return; }
    }
}
