using ClaudeCollection.Model;
using ClaudeCollection.Views;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using Windows.System;
using Windows.UI.Core;

namespace ClaudeCollection.Shell;

/// Runs the actions behind `Keys`. They belong to the window and, through `Press`, to the page of the messages; the terminal keeps every key for Claude Code.
sealed class Shortcuts
{
    readonly Dictionary<string, Func<bool>> actions = [];
    readonly MainWindow window;
    readonly UIElement root;
    Keys Keys => window.Store.Keys;

    public Shortcuts(MainWindow window, UIElement root)
    {
        this.window = window;
        this.root = root;
        var store = window.Store;
        Add(Keys.Reload, store.Reload);
        Add(Keys.NewProject, window.NewProject);
        Add(Keys.Settings, window.ShowSettings);
        Add(Keys.Search, () => { window.FocusSearch(); return Task.CompletedTask; });
        AddForProject(Keys.NewChat, path => window.Launch(path));
        AddForProject(Keys.Favorite, path => store.Toggle(store.Preferences.Favorites, path));
        AddForProject(Keys.Reveal, path => { Ui.Reveal(path); return Task.CompletedTask; });
        AddForProject(Keys.CopyPath, path => { Ui.Copy(path); return Task.CompletedTask; });
        AddForProject(Keys.Chats, _ => window.Go(0));
        AddForProject(Keys.Files, _ => window.Go(1));
        AddForProject(Keys.Git, _ => window.Go(2));
        // With a chat on screen Ctrl+Enter belongs to its messages.
        Add(Keys.ContinueLast, () => window.ContinueLast(store.Selected!),
            () => store.Selected != null && !(Keys[Keys.ContinueLast] == KeyCombo.Send && window.ShowsChats && store.VisibleChat != null));

        Listen();
        Keys.Changed += Listen;
        // Accelerators know only the keys that have a name in VirtualKey, and punctuation has none.
        root.AddHandler(UIElement.KeyDownEvent, new KeyEventHandler((_, e) =>
        {
            if (new KeyCombo((int)e.Key).IsSymbol && !IsDown(VirtualKey.Menu)) Press((int)e.Key, IsDown(VirtualKey.Control), IsDown(VirtualKey.Shift));
        }), true);
        // Otherwise the whole window would have a tooltip with the keys.
        root.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
    }

    void Listen()
    {
        root.KeyboardAccelerators.Clear();
        foreach (var combo in Keys.All.Select(s => Keys[s.Id]).OfType<KeyCombo>().Append(Keys.AlwaysReload).Where(c => !c.IsSymbol))
        {
            var accelerator = new KeyboardAccelerator
            {
                Key = (VirtualKey)combo.Code,
                Modifiers = (combo.Control ? VirtualKeyModifiers.Control : VirtualKeyModifiers.None) | (combo.Shift ? VirtualKeyModifiers.Shift : VirtualKeyModifiers.None),
            };
            accelerator.Invoked += (_, e) => e.Handled = Run(combo);
            root.KeyboardAccelerators.Add(accelerator);
        }
    }

    public static bool IsDown(VirtualKey key) => InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    void AddForProject(string id, Func<string, Task> action) => Add(id, () => action(window.Store.Selected!), () => window.Store.Selected != null);

    void Add(string id, Func<Task> action, Func<bool>? isAvailable = null) => actions[id] = () =>
    {
        if (window.Dialogs.IsOpen || isAvailable?.Invoke() == false) return false;
        window.Dialogs.Run(action);
        return true;
    };

    bool Run(KeyCombo combo)
    {
        var id = combo == Keys.AlwaysReload ? Keys.Reload : Keys.All.FirstOrDefault(s => Keys[s.Id] == combo)?.Id;
        return id != null && actions[id]();
    }

    /// A key pressed in the page of the messages, which Windows does not pass on.
    public void Press(int code, bool isControl, bool isShift) => Run(new KeyCombo(code, isControl, isShift));
}
