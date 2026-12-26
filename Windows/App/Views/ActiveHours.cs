using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace ClaudeCollection.Views;

/// The "Limiti" settings: the hours the weekly forecast counts. Each change is saved at once.
sealed partial class ActiveHours : StackPanel
{
    /// Numbers as the engine has them: 1 is Sunday.
    static readonly (int Number, string Short, string Name)[] Days =
    [
        (2, "lun", "lunedì"), (3, "mar", "martedì"), (4, "mer", "mercoledì"), (5, "gio", "giovedì"),
        (6, "ven", "venerdì"), (7, "sab", "sabato"), (1, "dom", "domenica"),
    ];
    static readonly List<Clock> Starts = Enumerable.Range(0, 48).Select(i => new Clock(i * 30)).ToList();
    static readonly List<Clock> Ends = Enumerable.Range(1, 48).Select(i => new Clock(i * 30)).ToList();

    sealed record Clock(int Minutes)
    {
        public override string ToString() => $"{Minutes / 60:00}:{Minutes % 60:00}";
    }

    readonly MainWindow window;
    readonly List<(int Number, ToggleButton Toggle)> toggles = [];
    readonly HashSet<int> days = [];
    readonly ComboBox start = new() { Header = "Dalle", MinWidth = 120, ItemsSource = Starts };
    readonly ComboBox end = new() { Header = "Alle", MinWidth = 120 };
    int startMinutes, endMinutes;
    /// True while the controls are filled from the engine, so that it does not count as a change.
    bool loading;

    public ActiveHours(MainWindow window)
    {
        this.window = window;
        Spacing = 10;
        var toggleRow = Ui.Row(4);
        foreach (var (number, shortName, name) in Days)
        {
            var toggle = new ToggleButton { Content = shortName, MinWidth = 52 };
            ToolTipService.SetToolTip(toggle, name);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, name);
            toggle.Click += (_, _) => Toggled(number, toggle.IsChecked == true);
            toggles.Add((number, toggle));
            toggleRow.Children.Add(toggle);
        }
        start.SelectionChanged += (_, _) => { if (!loading && start.SelectedItem is Clock from) StartChanged(from.Minutes); };
        end.SelectionChanged += (_, _) => { if (!loading && end.SelectedItem is Clock to) EndChanged(to.Minutes); };

        Children.Add(Ui.Text("Limiti", bold: true));
        Children.Add(toggleRow);
        Children.Add(Ui.Row(12, start, end));
        Children.Add(Ui.Text("La previsione settimanale conta solo queste ore.", 12, secondary: true, wrap: true));

        Loaded += (_, _) => { window.Store.LimitsChanged -= Load; window.Store.LimitsChanged += Load; Load(); };
        Unloaded += (_, _) => window.Store.LimitsChanged -= Load;
    }

    void Load()
    {
        if (window.Store.Limits["hours"] is not JsonObject hours) return;
        var active = (hours["days"] as JsonArray ?? []).Select(day => (int)day!.GetValue<double>()).ToHashSet();
        int from = (int)hours.Number("start"), to = (int)hours.Number("end");
        // New readings arrive all the time: filling the lists again would close an open one.
        if (days.SetEquals(active) && from == startMinutes && to == endMinutes) return;
        loading = true;
        days.Clear();
        days.UnionWith(active);
        startMinutes = from;
        endMinutes = to;
        start.SelectedItem = Starts.FirstOrDefault(c => c.Minutes == startMinutes);
        loading = false;
        FillEnds();
        RefreshToggles();
    }

    /// The end can only be after the start, and never past midnight.
    void FillEnds()
    {
        loading = true;
        var choices = Ends.Where(c => c.Minutes > startMinutes).ToList();
        end.ItemsSource = choices;
        end.SelectedItem = choices.FirstOrDefault(c => c.Minutes == endMinutes) ?? choices.FirstOrDefault();
        if (end.SelectedItem is Clock chosen) endMinutes = chosen.Minutes;
        loading = false;
    }

    void Toggled(int number, bool on)
    {
        if (on) days.Add(number);
        else days.Remove(number);
        Save();
    }

    void StartChanged(int minutes)
    {
        startMinutes = minutes;
        if (endMinutes <= startMinutes) endMinutes = Math.Min(startMinutes + 30, 1440);
        FillEnds();
        Save();
    }

    void EndChanged(int minutes)
    {
        endMinutes = minutes;
        Save();
    }

    void Save()
    {
        RefreshToggles();
        var parameters = new JsonObject
        {
            ["days"] = new JsonArray(days.Order().Select(d => (JsonNode?)JsonValue.Create(d)).ToArray()),
            ["start"] = startMinutes,
            ["end"] = endMinutes,
        };
        window.Dialogs.Run(() => window.Store.Engine.Ask("limits.setHours", parameters));
    }

    /// The last active day cannot be turned off.
    void RefreshToggles()
    {
        foreach (var (number, toggle) in toggles)
        {
            toggle.IsChecked = days.Contains(number);
            toggle.IsEnabled = !(days.Count == 1 && days.Contains(number));
        }
    }
}
