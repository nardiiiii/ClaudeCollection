using ClaudeCollection.Model;
using ClaudeCollection.Shell;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace ClaudeCollection.Views;

/// The "Scorciatoie" settings: a click on the keys of an action, then the new ones. Each change is saved at once.
sealed partial class ShortcutSettings : StackPanel
{
    sealed record Row(Keys.Shortcut Shortcut, Button Record, Button Reset, TextBlock Problem);

    readonly Keys keys;
    readonly List<Row> rows = [];
    readonly Button resetAll;
    Row? recording;

    public ShortcutSettings(Keys keys)
    {
        this.keys = keys;
        Spacing = 8;
        foreach (var shortcut in Keys.All)
        {
            var row = new Row(shortcut, new Button { MinWidth = 150 }, Ui.IconButton(Icons.Undo, $"Ripristina “{shortcut.Title}”"), Ui.Text("", 12, wrap: true));
            row.Problem.Foreground = Ui.Red();
            row.Problem.Visibility = Visibility.Collapsed;
            row.Record.Click += (_, _) => Start(recording == row ? null : row);
            row.Record.PreviewKeyDown += (_, e) => Pressed(row, e);
            row.Record.LostFocus += (_, _) => { if (recording == row) Start(null); };
            row.Reset.Click += (_, _) => Choose(row, shortcut.Standard);
            var line = Ui.Columns(Ui.Rest, Ui.Fit, Ui.Fit);
            line.ColumnSpacing = 4;
            line.Children.Add(Ui.Text(shortcut.Title).At(0, 0));
            line.Children.Add(row.Reset.At(0, 1));
            line.Children.Add(row.Record.At(0, 2));
            rows.Add(row);
            Children.Add(Ui.Column(2, line, row.Problem));
        }
        resetAll = Ui.Button("Ripristina tutte", () => { Start(null); keys.ResetAll(); Update(); });
        resetAll.Margin = new Thickness(0, 8, 0, 0);
        Children.Add(resetAll);
        Update();
    }

    void Start(Row? row)
    {
        row?.Record.Focus(FocusState.Programmatic); // a click by an assistive tool leaves it where it was
        recording = row;
        foreach (var other in rows) other.Problem.Visibility = Visibility.Collapsed;
        Update();
    }

    void Update()
    {
        foreach (var row in rows)
        {
            var text = row == recording ? "Premi i tasti…" : keys.Text(row.Shortcut.Id) ?? "Nessuna";
            row.Record.Content = text;
            AutomationProperties.SetName(row.Record, $"{row.Shortcut.Title}: {text}");
            row.Reset.Visibility = keys.IsStandard(row.Shortcut.Id) ? Visibility.Collapsed : Visibility.Visible;
        }
        resetAll.IsEnabled = !keys.AreStandard;
    }

    /// Before anything else sees the key: Esc would close the dialog.
    void Pressed(Row row, KeyRoutedEventArgs e)
    {
        if (recording != row || e.Key == VirtualKey.Tab) return; // Tab leaves the button, which stops
        e.Handled = true;
        if (e.KeyStatus.WasKeyDown || e.Key is VirtualKey.Control or VirtualKey.Shift or VirtualKey.Menu or VirtualKey.LeftWindows or VirtualKey.RightWindows
            or >= VirtualKey.LeftShift and <= VirtualKey.RightMenu) return;
        bool isControl = Shortcuts.IsDown(VirtualKey.Control), isShift = Shortcuts.IsDown(VirtualKey.Shift);
        if (Shortcuts.IsDown(VirtualKey.Menu)) Refuse(row, "Alt non si può usare: con Ctrl serve a scrivere caratteri come @ e €.");
        else if (e.Key == VirtualKey.Escape) Start(null);
        else if (e.Key is VirtualKey.Back or VirtualKey.Delete && !isControl && !isShift) Choose(row, null);
        else Choose(row, new KeyCombo((int)e.Key, isControl, isShift));
    }

    void Choose(Row row, KeyCombo? combo)
    {
        if (combo != null && keys.Problem(combo, row.Shortcut.Id) is { } problem) { Refuse(row, problem); return; }
        keys.Set(row.Shortcut.Id, combo);
        Start(null);
    }

    void Refuse(Row row, string problem)
    {
        foreach (var other in rows) other.Problem.Visibility = Visibility.Collapsed;
        row.Problem.Text = problem;
        row.Problem.Visibility = Visibility.Visible;
    }
}
