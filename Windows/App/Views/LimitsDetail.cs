using System.Text.Json.Nodes;
using ClaudeCollection.Engines;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace ClaudeCollection.Views;

/// The limits in detail: the two readings, the rulers and the week. Drawn with shapes; the engine has already written every text and number.
sealed class LimitsDetail(MainWindow window)
{
    const double ChartHeight = 190, Axis = 38, Foot = 18, Top = 8;

    readonly ScrollViewer view = new() { Padding = new Thickness(0, 0, 16, 0) };
    readonly StackPanel body = new() { Spacing = 18 };
    readonly TextBlock title = Ui.Text("Limiti di Claude", 14, bold: true);
    readonly TextBlock age = Ui.Text("", 12);
    readonly TextBlock working = Ui.Text("", 12);
    readonly WorkingDot dot = new();
    readonly StackPanel workingRow = Ui.Row(5);
    readonly Button settings = new()
    {
        Content = Ui.Row(4, Ui.Icon(Icons.Settings, 12), Ui.Text("Impostazioni", 12)),
        Background = new SolidColorBrush(Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(4, 2, 4, 2),
    };
    readonly RefreshControl refresh = new(window);
    bool dark;

    public async Task Show()
    {
        // As wide as on the Mac, 640 points, less when the window is narrower.
        view.Width = Math.Min(640, Math.Max(320, (window.Content.XamlRoot?.Size.Width ?? 800) - 120));
        view.Content = Ui.Column(18, Header(), body);
        view.Loaded += (_, _) => Render();
        view.ActualThemeChanged += (_, _) => Render();
        var dialog = new ContentDialog { CloseButtonText = "Chiudi", Content = view };
        dialog.Resources["ContentDialogMaxWidth"] = 760.0;
        window.Store.LimitsChanged += Render;
        dialog.Closed += (_, _) => window.Store.LimitsChanged -= Render;
        Render();
        await window.Dialogs.Show(dialog);
    }

    UIElement Header()
    {
        Ui.Themed(settings, "TextFillColorSecondaryBrush", brush => settings.Foreground = brush);
        settings.Click += (_, _) =>
        {
            // The detail closes first: the settings are a dialog of their own.
            window.Dialogs.Dismiss();
            window.Dialogs.Run(() => window.ShowSettings("limits"));
        };
        workingRow.Children.Add(dot.Shape);
        workingRow.Children.Add(working);
        var header = Ui.Columns(Ui.Fit, Ui.Rest, Ui.Fit);
        header.Children.Add(Ui.Row(10, title, workingRow).At(0, 0));
        header.Children.Add(Ui.Row(10, settings, age, refresh).At(0, 2));
        return header;
    }

    /// Rebuilds everything from the state of the engine; the header controls stay.
    void Render()
    {
        var limits = window.Store.Limits;
        dark = view.ActualTheme == ElementTheme.Dark;
        var busy = window.Store.OpenChats.Count(c => c.Text("status") == "working");
        working.Text = busy == 1 ? "1 chat al lavoro" : $"{busy} chat al lavoro";
        working.Foreground = LimitColors.Theme("TextFillColorSecondaryBrush");
        workingRow.Visibility = busy > 0 ? Visibility.Visible : Visibility.Collapsed;
        dot.Set(busy > 0, dark);
        var last = limits.Text("age");
        age.Text = last.Length > 0 ? $"letti {last}" : "";
        age.Foreground = LimitColors.Theme("TextFillColorSecondaryBrush");
        age.Visibility = last.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        refresh.SetUpdating(limits.Flag("isUpdating"));

        body.Children.Clear();
        if (limits.Count > 0)
        {
            if (!limits.Flag("isAvailable")) body.Children.Add(LimitDraw.Tone("Nessun limite di abbonamento", 12, "TextFillColorSecondaryBrush"));
            else
            {
                var windows = limits.List("windows").ToList();
                var read = windows.Where(w => w["used"] is not null).ToList();
                if (read.Count > 0)
                {
                    var verdicts = Ui.Columns(Enumerable.Repeat(Ui.Rest, read.Count).ToArray());
                    for (var i = 0; i < read.Count; i++) verdicts.Children.Add(Verdict(read[i], i == read.Count - 1).At(0, i));
                    body.Children.Add(verdicts);
                }
                var rulers = Ui.Column(12);
                foreach (var limit in windows) rulers.Children.Add(Ruler(limit));
                body.Children.Add(rulers);
                if (limits["chart"] is JsonObject chart) body.Children.Add(Chart(new LimitWeek(chart)));
            }
        }
        body.Children.Add(LimitDraw.Tone("I limiti riguardano tutto l'account, anche l'uso fuori da questa app.", 11, "TextFillColorTertiaryBrush", wrap: true));
    }

    Brush TintOf(JsonObject limit) => limit.Flag("isOld") ? LimitColors.Theme("TextFillColorSecondaryBrush") : LimitColors.Risk(limit.Text("state"), dark);

    Grid Verdict(JsonObject limit, bool isLast)
    {
        var isOld = limit.Flag("isOld");
        var words = Ui.Column(3,
            LimitDraw.Tone(limit.Text("one"), 17, isOld ? "TextFillColorSecondaryBrush" : "TextFillColorPrimaryBrush", bold: true, wrap: true),
            LimitDraw.Tone(limit.Text("two"), 12, "TextFillColorSecondaryBrush", wrap: true));
        words.Margin = new Thickness(10, 0, 0, 0);
        var row = Ui.Columns(new GridLength(2.5), Ui.Rest);
        row.Margin = new Thickness(0, 0, isLast ? 0 : 20, 0);
        row.Children.Add(new Rectangle { RadiusX = 1, RadiusY = 1, Fill = TintOf(limit) });
        row.Children.Add(words.At(0, 1));
        return row;
    }

    UIElement Ruler(JsonObject limit)
    {
        var head = Ui.Columns(Ui.Rest, Ui.Fit);
        head.Children.Add(Ui.Row(6, Ui.Claude(14), LimitDraw.Tone(limit.Text("name"), 13, "TextFillColorPrimaryBrush", bold: true)).At(0, 0));
        var side = Ui.Row(10);
        if (limit["used"] is null) side.Children.Add(LimitDraw.Tone("in attesa di una lettura", 12, "TextFillColorSecondaryBrush"));
        else
        {
            if (limit.Flag("isOld")) side.Children.Add(LimitDraw.Tone($"letto {limit.Text("age")}", 12, "TextFillColorTertiaryBrush"));
            side.Children.Add(LimitDraw.Tone(limit.Text("pace"), 12, "TextFillColorSecondaryBrush"));
            side.Children.Add(LimitDraw.Mono(limit.Text("percent"), 17));
            side.Children.Add(LimitDraw.Tone(limit.Text("reset"), 12, "TextFillColorSecondaryBrush"));
        }
        head.Children.Add(side.At(0, 1));
        var bar = new Canvas { Height = 44, Background = new SolidColorBrush(Colors.Transparent) };
        bar.SizeChanged += (_, _) => DrawBar(bar, limit);
        return Ui.Column(5, head, bar);
    }

    /// The use so far, hatched what this pace will use, the label, the tick of the even pace and the days or hours below.
    void DrawBar(Canvas c, JsonObject limit)
    {
        c.Children.Clear();
        var width = c.ActualWidth;
        if (width <= 0 || limit["used"] is null) return;
        const double h = 20, top = 3;
        var state = limit.Text("state");
        var isOut = state == "out";
        var secondary = LimitColors.Theme("TextFillColorSecondaryBrush");
        var tertiary = LimitColors.Theme("TextFillColorTertiaryBrush");
        var primary = LimitColors.Theme("TextFillColorPrimaryBrush");
        var tint = TintOf(limit);
        double X(double percent) => width * Math.Clamp(percent, 0, 100) / 100;
        double Frac(double fraction) => width * Math.Clamp(fraction, 0, 1);

        var used = X(limit.Number("used"));
        var end = X(isOut ? 100 : limit.Number("projected"));
        LimitDraw.Fill(c, 0, top, width, h, LimitColors.Ink(26), 4);
        LimitDraw.Bar(c, 0, top, used, h, tint, 4, roundRight: used >= width - 4);
        if (!isOut && end - used >= 2)
        {
            // The room the current pace will use, hatched from just after the use.
            var layer = LimitDraw.Clipped(c, used + 2, top, end - used - 2, h);
            var ink = state == "ok" ? secondary : tint;
            for (var i = used - h; i < end + h; i += 6) LimitDraw.Line(layer, i, top + h, i + h, top, ink, 1.5, opacity: 0.6);
        }

        var label = limit.Text("bar");
        if (label != "")
        {
            var dry = limit.Flag("isDry");
            var text = LimitDraw.Label(label, 11, dry ? tint : secondary);
            var size = LimitDraw.Measure(text);
            if (dry && end - used >= size.Width + 24)
            {
                // On a plate, or the hatching would run through the words.
                LimitDraw.Fill(c, end - size.Width - 18, top + 2, size.Width + 12, h - 4, LimitColors.Theme("ContentDialogBackground"), 3);
                LimitDraw.Place(c, text, end - size.Width - 12, top + (h - size.Height) / 2);
            }
            else if (!dry && width - end >= size.Width + 12) LimitDraw.Place(c, text, end + 6, top + (h - size.Height) / 2);
        }

        LimitDraw.Fill(c, X(limit.Number("even")) - 1, 0, 2, h + 6, primary);
        var ticks = limit.List("ticks").ToList();
        for (var i = 0; i < ticks.Count; i++)
        {
            var tick = ticks[i];
            var from = Frac(tick.Number("from"));
            var to = Frac(tick.Number("to"));
            // The first tick starts at the window's start, which has no mark. The weekly one needs less room than the five hours.
            if (i > 0) LimitDraw.Fill(c, from, h + 9, 1, 4, tertiary);
            var current = tick.Flag("isNow");
            var text = LimitDraw.Label(tick.Text("label"), 10.5, current ? primary : tertiary, current);
            if (to - from >= (limit.Text("name") == "Settimana" ? 26 : 40)) LimitDraw.Place(c, text, from + 4, h + 10);
        }
    }

    /// The week so far, the even pace, where the current pace leads, the breaks and the names of the lines.
    UIElement Chart(LimitWeek week)
    {
        var plot = new Canvas();
        var overlay = new Canvas { Background = new SolidColorBrush(Colors.Transparent) };
        var cursor = new Line { Y1 = Top, Y2 = ChartHeight - Foot, StrokeThickness = 1, Visibility = Visibility.Collapsed };
        cursor.Stroke = LimitColors.Theme("TextFillColorSecondaryBrush");
        overlay.Children.Add(cursor);
        // The head says the breaks, or what is under the pointer.
        var idle = week.HasBreaks ? "ombreggiate: ore non attive" : "";
        var caption = Ui.Text(idle, 11);
        caption.Foreground = LimitColors.Theme("TextFillColorTertiaryBrush");
        plot.SizeChanged += (_, _) => DrawWeek(plot, week);
        void Leave()
        {
            cursor.Visibility = Visibility.Collapsed;
            caption.Text = idle;
        }
        overlay.PointerMoved += (_, e) =>
        {
            var x = e.GetCurrentPoint(overlay).Position.X;
            if (x < Axis)
            {
                Leave();
                return;
            }
            var share = Math.Clamp((x - Axis) / Math.Max(1, overlay.ActualWidth - Axis), 0, 1);
            caption.Text = Caption(week, week.Start + (week.End - week.Start) * share);
            cursor.X1 = cursor.X2 = x;
            cursor.Visibility = Visibility.Visible;
        };
        overlay.PointerExited += (_, _) => Leave();

        var host = new Grid { Height = ChartHeight };
        host.Children.Add(plot);
        host.Children.Add(overlay);
        var head = Ui.Columns(Ui.Rest, Ui.Fit);
        head.Children.Add(Ui.Row(6, Ui.Claude(13), Ui.Text("Settimana", 12, bold: true)).At(0, 0));
        head.Children.Add(caption.At(0, 1));
        return Ui.Column(8, head, host);
    }

    /// "oggi 14:30: 42% usato, ritmo 35%", "domani ...", or the weekday, as on the Mac.
    static string Caption(LimitWeek week, double date)
    {
        var past = date <= week.Now;
        var line = LimitWeek.At(past ? week.UsedLine : week.Projection, date);
        var here = line is double value ? Percent(value) : "–";
        var pace = Percent(LimitWeek.At(week.Even, date) ?? 0);
        var local = Local(date);
        var today = Local(week.Now).Date;
        var day = local.Date == today ? "oggi"
            : local.Date == today.AddDays(1) ? "domani"
            : week.Days.LastOrDefault(d => date >= d.From).Label ?? "";
        return $"{day} {local:HH:mm}: {here} {(past ? "usato" : "previsto")}, ritmo {pace}".TrimStart();
    }

    static DateTime Local(double milliseconds) => DateTimeOffset.FromUnixTimeMilliseconds((long)milliseconds).LocalDateTime;

    static string Percent(double value) => $"{Math.Round(value, MidpointRounding.AwayFromZero):0}%";

    void DrawWeek(Canvas c, LimitWeek week)
    {
        c.Children.Clear();
        var width = c.ActualWidth;
        if (width <= 0) return;
        const double x0 = Axis, y0 = Top, y1 = ChartHeight - Foot;
        var x1 = width - 1;
        double X(double ms) => week.Px(ms, x0, x1);
        double Y(double value) => y1 - (y1 - y0) * Math.Clamp(value, 0, 100) / 100;
        var secondary = LimitColors.Theme("TextFillColorSecondaryBrush");
        var tertiary = LimitColors.Theme("TextFillColorTertiaryBrush");
        var primary = LimitColors.Theme("TextFillColorPrimaryBrush");
        var tint = week.IsOld ? secondary : LimitColors.Risk(week.State, dark);
        var claude = LimitColors.Claude(dark);

        // Breaks: the hours that do not count.
        var from = week.Start;
        foreach (var (a, b) in week.Spans.Append((week.End, week.End)))
        {
            if (a > from) LimitDraw.Fill(c, X(from), y0, X(a) - X(from), y1 - y0, LimitColors.Ink(13));
            from = b;
        }
        foreach (var v in new[] { 25.0, 50, 75 }) LimitDraw.Fill(c, x0, Y(v), x1 - x0, 0.5, LimitColors.Ink(26));
        LimitDraw.Line(c, x0, Y(100), x1, Y(100), LimitColors.Ink(64), 1, dash: [2, 3]);
        LimitDraw.Fill(c, x0, y1, x1 - x0, 1, LimitColors.Ink(51));
        foreach (var v in new[] { 50.0, 100 })
        {
            var label = LimitDraw.Label(Percent(v), 10.5, tertiary);
            LimitDraw.Place(c, label, x0 - 6 - LimitDraw.Measure(label).Width, Y(v) - LimitDraw.Measure(label).Height / 2);
        }
        for (var i = 0; i < week.Days.Count; i++)
        {
            var day = week.Days[i];
            var a = X(day.From);
            // The first day starts at the window's start, which has no mark.
            if (i > 0) LimitDraw.Fill(c, a, y1, 1, 5, LimitColors.Ink(51));
            if (X(day.To) - a >= 28) LimitDraw.Place(c, LimitDraw.Label(day.Label, 10.5, tertiary), a + 4, y1 + 4);
        }

        // The stretch without any left: hatched.
        if (week.RunsOut is double runsOut)
        {
            var layer = LimitDraw.Clipped(c, X(runsOut), y0, x1 - X(runsOut), y1 - y0);
            for (var i = X(runsOut) - (y1 - y0); i < x1; i += 7) LimitDraw.Line(layer, i, y1, i + y1 - y0, y0, tint, opacity: 0.25);
        }

        // The use so far, the even pace, the projection, a recent surge, then the use again on top.
        var usedPoints = week.UsedLine.Select(p => (X(p.X), Y(p.Y))).ToList();
        var area = new Polygon { Fill = claude, Opacity = 0.45 };
        area.Points = LimitDraw.Points(usedPoints.Append((X(week.Now), y1)).Append((X(week.Start), y1)));
        c.Children.Add(area);
        LimitDraw.Poly(c, week.Even.Select(p => (X(p.X), Y(p.Y))), secondary, 1);
        if (week.Projection.Count > 0) LimitDraw.Poly(c, week.Projection.Select(p => (X(p.X), Y(p.Y))), tint, 1.5, dash: [4, 3]);
        if (week.Burst.Count == 2) LimitDraw.Line(c, X(week.Burst[0].X), Y(week.Burst[0].Y), X(week.Burst[1].X), Y(week.Burst[1].Y), tint, 1.5, dash: [2, 3], opacity: 0.6);
        LimitDraw.Poly(c, usedPoints, primary, 1.5);
        LimitDraw.Fill(c, X(week.Now), y0, 1, y1 - y0, LimitColors.Ink(64));
        var marker = new Ellipse { Width = 7, Height = 7, Fill = primary };
        LimitDraw.Place(c, marker, X(week.Now) - 3.5, Y(week.Used) - 3.5);

        // The names of the lines: the upper one above its line, the lower one below, so that they cross neither.
        void Name(string text, Brush brush, List<(double X, double Y)> points, bool upper)
        {
            if (text == "" || points.Count == 0) return;
            var label = LimitDraw.Label(text, 11, brush);
            var size = LimitDraw.Measure(label);
            double Height(double x) => Y(LimitWeek.At(points, week.Start + (week.End - week.Start) * (x - x0) / (x1 - x0)) ?? points[^1].Y);
            var right = x1 - 4;
            // Lines only go up: the upper name moves left until it fits above its right end, the lower one stays under its left end.
            if (upper) while (right - size.Width > x0 && Height(right) - size.Height - 4 < y0 + 2) right -= 8;
            var left = right - size.Width;
            var top = upper ? Height(right) - size.Height - 4 : Math.Min(y1 - size.Height - 2, Height(left) + 4);
            if (week.RunsOut is double r && left + size.Width > X(r)) LimitDraw.Fill(c, left - 4, top - 1, size.Width + 8, size.Height + 2, LimitColors.Theme("ContentDialogBackground"), 3);
            LimitDraw.Place(c, label, left, top);
        }
        Name(week.Names.Text("even"), secondary, week.Even, upper: !week.IsAhead);
        if (week.RunsOut is double ro)
        {
            LimitDraw.Fill(c, X(ro) - 4, Y(100) - 4, 8, 8, tint, 4);
            var words = LimitDraw.Label(week.Names.Text("without"), 11, tint);
            var size = LimitDraw.Measure(words);
            var left = Math.Min(X(ro) + 7, x1 - size.Width - 4);
            LimitDraw.Fill(c, left - 4, y1 - size.Height - 6, size.Width + 8, size.Height + 2, LimitColors.Theme("ContentDialogBackground"), 3);
            LimitDraw.Place(c, words, left, y1 - size.Height - 5);
        }
        else Name(week.Names.Text("projection"), tint, week.Projection, upper: week.IsAhead);
    }
}

/// A line of the week chart, the way the engine gives it. Times are milliseconds, values go from 0 to 100.
sealed class LimitWeek(JsonObject c)
{
    public double Start { get; } = c.Number("start");
    public double End { get; } = c.Number("end");
    public double Now { get; } = c.Number("now");
    public double? RunsOut { get; } = Maybe(c, "runsOut");
    public double Used { get; } = c.Number("used");
    public string State { get; } = c.Text("state");
    public bool IsOld { get; } = c.Flag("isOld");
    public bool HasBreaks { get; } = c.Flag("hasBreaks");
    public bool IsAhead { get; } = c.Flag("isAhead");
    /// The active hours, as (start, end) pairs.
    public List<(double X, double Y)> Spans { get; } = Pairs(c["spans"]);
    public List<(double X, double Y)> Even { get; } = Pairs(c["even"]);
    public List<(double X, double Y)> UsedLine { get; } = Pairs(c["usedLine"]);
    public List<(double X, double Y)> Projection { get; } = Pairs(c["projection"]);
    public List<(double X, double Y)> Burst { get; } = Pairs(c["burst"]);
    public List<(double From, double To, string Label)> Days { get; } = c.List("days").Select(d => (d.Number("from"), d.Number("to"), d.Text("label"))).ToList();
    public JsonObject Names { get; } = c["names"] as JsonObject ?? [];

    /// The horizontal position of a time between the two given edges.
    public double Px(double ms, double x0, double x1) => x0 + (x1 - x0) * (ms - Start) / (End - Start);

    /// The value of a broken line at a time, or null outside it.
    public static double? At(List<(double X, double Y)> points, double x)
    {
        if (points.Count == 0 || x < points[0].X || x > points[^1].X) return null;
        for (var i = 1; i < points.Count; i++)
        {
            var (a, b) = (points[i - 1], points[i]);
            if (x <= b.X) return b.X - a.X <= 0 ? b.Y : a.Y + (b.Y - a.Y) * (x - a.X) / (b.X - a.X);
        }
        return points[^1].Y;
    }

    static List<(double X, double Y)> Pairs(JsonNode? node) =>
        (node as JsonArray)?.OfType<JsonArray>().Where(p => p[0] is not null && p[1] is not null).Select(p => (p[0]!.GetValue<double>(), p[1]!.GetValue<double>())).ToList() ?? [];

    static double? Maybe(JsonObject o, string name) => o[name] is JsonValue v && v.TryGetValue(out double d) ? d : null;
}

/// Shapes and text on a canvas, with the few helpers the limits need.
static class LimitDraw
{
    public static TextBlock Mono(string text, double size) => new()
    {
        Text = text, FontSize = size, FontWeight = FontWeights.SemiBold, FontFamily = new FontFamily("Consolas"), VerticalAlignment = VerticalAlignment.Center,
    };

    /// Text in one of the theme's text colours, by its key.
    public static TextBlock Tone(string text, double size, string key, bool bold = false, bool wrap = false)
    {
        var block = Ui.Text(text, size, bold: bold, wrap: wrap);
        block.Foreground = LimitColors.Theme(key);
        return block;
    }

    public static TextBlock Label(string text, double size, Brush brush, bool bold = false)
    {
        var label = Ui.Text(text, size, bold: bold);
        label.Foreground = brush;
        return label;
    }

    public static Windows.Foundation.Size Measure(UIElement element)
    {
        element.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        return element.DesiredSize;
    }

    public static void Place(Canvas c, UIElement element, double x, double y)
    {
        Canvas.SetLeft(element, x);
        Canvas.SetTop(element, y);
        c.Children.Add(element);
    }

    public static void Fill(Canvas c, double x, double y, double width, double height, Brush fill, double radius = 0)
    {
        var box = new Rectangle { Width = Math.Max(0, width), Height = Math.Max(0, height), Fill = fill, RadiusX = radius, RadiusY = radius };
        Place(c, box, x, y);
    }

    /// A bar whose left corners are rounded, as the track's; its right ones only where it reaches the end of the track.
    public static void Bar(Canvas c, double x, double y, double width, double height, Brush fill, double radius, bool roundRight)
    {
        if (width <= 0) return;
        var r = Math.Min(radius, Math.Min(width, height) / 2);
        var rr = roundRight ? r : 0;
        var figure = new PathFigure { StartPoint = new Windows.Foundation.Point(x + r, y), IsClosed = true };
        void Straight(double px, double py) => figure.Segments.Add(new LineSegment { Point = new Windows.Foundation.Point(px, py) });
        void Corner(double px, double py) => figure.Segments.Add(new ArcSegment { Point = new Windows.Foundation.Point(px, py), Size = new Windows.Foundation.Size(r, r), SweepDirection = SweepDirection.Clockwise });
        Straight(x + width - rr, y);
        if (roundRight) Corner(x + width, y + r);
        Straight(x + width, y + height - rr);
        if (roundRight) Corner(x + width - r, y + height);
        Straight(x + r, y + height);
        Corner(x, y + height - r);
        Straight(x, y + r);
        Corner(x + r, y);
        c.Children.Add(new Microsoft.UI.Xaml.Shapes.Path { Data = new PathGeometry { Figures = { figure } }, Fill = fill });
    }

    public static Line Line(Canvas c, double x1, double y1, double x2, double y2, Brush stroke, double thickness = 1, double[]? dash = null, double opacity = 1)
    {
        var line = new Line { X1 = x1, Y1 = y1, X2 = x2, Y2 = y2, Stroke = stroke, StrokeThickness = thickness, Opacity = opacity };
        if (dash is not null)
        {
            line.StrokeDashArray = new DoubleCollection();
            foreach (var d in dash) line.StrokeDashArray.Add(d);
        }
        c.Children.Add(line);
        return line;
    }

    public static void Poly(Canvas c, IEnumerable<(double X, double Y)> points, Brush stroke, double thickness, double[]? dash = null)
    {
        var line = new Polyline { Points = Points(points), Stroke = stroke, StrokeThickness = thickness };
        if (dash is not null)
        {
            line.StrokeDashArray = new DoubleCollection();
            foreach (var d in dash) line.StrokeDashArray.Add(d);
        }
        c.Children.Add(line);
    }

    public static PointCollection Points(IEnumerable<(double X, double Y)> points)
    {
        var collection = new PointCollection();
        foreach (var (x, y) in points) collection.Add(new Windows.Foundation.Point(x, y));
        return collection;
    }

    /// A layer that shows only the given rectangle: lines drawn on it are clipped there.
    public static Canvas Clipped(Canvas c, double x, double y, double width, double height)
    {
        var layer = new Canvas { Width = c.ActualWidth, Height = c.ActualHeight, Clip = new RectangleGeometry { Rect = new Windows.Foundation.Rect(x, y, Math.Max(0, width), Math.Max(0, height)) } };
        c.Children.Add(layer);
        return layer;
    }
}
