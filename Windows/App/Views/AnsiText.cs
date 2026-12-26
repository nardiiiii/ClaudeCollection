using System.Text;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace ClaudeCollection.Views;

/// Terminal output with ANSI escape sequences as runs of text. Same rules as Sources/Chat/AnsiText.swift.
static class AnsiText
{
    // The eight colours, readable on both themes; 0 means "the default text colour".
    static readonly uint[] LightColours = [0, 0xC42B1C, 0x107C10, 0xA05A00, 0x0063B1, 0x8031A6, 0x007C86, 0];
    static readonly uint[] DarkColours = [0, 0xFF6B6B, 0x6CCB5F, 0xFFB347, 0x6CB6FF, 0xC39BFF, 0x5FD3DB, 0];
    static readonly int[] CubeLevels = [0, 95, 135, 175, 215, 255];

    /// The runs of the text, with line breaks as LineBreak elements. Escape sequences other than colours and styles are dropped.
    public static List<Inline> Runs(string text, bool dark)
    {
        var output = new Output(dark);
        output.Feed(text);
        output.Flush();
        var inlines = new List<Inline>();
        foreach (var (part, style) in output.Runs)
        {
            var lines = part.Split('\n');
            for (var i = 0; i < lines.Length; i++)
            {
                if (i > 0) inlines.Add(new LineBreak());
                if (lines[i].Length > 0) inlines.Add(Make(lines[i], style, dark));
            }
        }
        return inlines;
    }

    sealed record Style
    {
        public Color? Fg;
        public bool Bold, Dim, Italic, Underline, Strike;
    }

    static Run Make(string text, Style style, bool dark)
    {
        var run = new Run { Text = text };
        var fg = style.Fg ?? (style.Dim ? Grey(dark) : null);
        if (fg is { } foreground) run.Foreground = new SolidColorBrush(foreground);
        if (style.Bold) run.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        if (style.Italic) run.FontStyle = Windows.UI.Text.FontStyle.Italic;
        var decorations = Windows.UI.Text.TextDecorations.None;
        if (style.Underline) decorations |= Windows.UI.Text.TextDecorations.Underline;
        if (style.Strike) decorations |= Windows.UI.Text.TextDecorations.Strikethrough;
        run.TextDecorations = decorations;
        return run;
    }

    static Color Grey(bool dark) => Rgb(dark ? 0x9E9E9Eu : 0x6E6E6Eu);

    static Color Rgb(uint hex) => Color.FromArgb(255, (byte)(hex >> 16), (byte)(hex >> 8), (byte)hex);

    static Color Rgb(int r, int g, int b) => Color.FromArgb(255, (byte)Math.Clamp(r, 0, 255), (byte)Math.Clamp(g, 0, 255), (byte)Math.Clamp(b, 0, 255));

    sealed class Output(bool dark)
    {
        public readonly List<(string Text, Style Style)> Runs = [];
        readonly StringBuilder pending = new();
        Style style = new();
        /// Index in Runs where the current line starts.
        int lineStart;

        public void Feed(string text)
        {
            var i = 0;
            while (i < text.Length)
            {
                switch (text[i])
                {
                    case '\u001B': i = Escape(text, i); break;
                    case '\n':
                        Newline();
                        i++;
                        break;
                    case '\r':
                        // A "\r" before "\n" is part of the newline; one at the end of the text rewrites nothing.
                        while (i < text.Length && text[i] == '\r') i++;
                        if (i < text.Length && text[i] != '\n') CarriageReturn();
                        break;
                    default:
                        pending.Append(text[i]);
                        i++;
                        break;
                }
            }
        }

        public void Flush()
        {
            if (pending.Length == 0) return;
            Runs.Add((pending.ToString(), style));
            pending.Clear();
        }

        /// Handles the sequence starting at start and returns the index after it.
        int Escape(string text, int start)
        {
            if (start + 1 >= text.Length) return text.Length;
            switch (text[start + 1])
            {
                case '[':
                {
                    var end = start + 2;
                    while (end < text.Length && text[end] >= 0x20 && text[end] <= 0x3F) end++;
                    if (end >= text.Length || text[end] < 0x40 || text[end] > 0x7E) return end;
                    if (text[end] == 'm')
                    {
                        Flush();
                        ApplySgr(text.Substring(start + 2, end - start - 2));
                    }
                    return end + 1;
                }
                case ']':
                {
                    // OSC (hyperlinks, titles): the sequence is dropped, the visible text outside it stays.
                    var end = start + 2;
                    while (end < text.Length)
                    {
                        if (text[end] == '\a') return end + 1;
                        if (text[end] == '\u001B') return Math.Min(end + 2, text.Length);
                        end++;
                    }
                    return text.Length;
                }
                default:
                    // Control characters after a lone ESC are kept, so newlines survive.
                    return start + (text[start + 1] < 0x20 ? 1 : 2);
            }
        }

        void ApplySgr(string parameters)
        {
            var codes = parameters.Length == 0 ? [0] : parameters.Split(';').Select(p => int.TryParse(p, out var n) ? n : 0).ToArray();
            for (var k = 0; k < codes.Length; k++)
            {
                var code = codes[k];
                switch (code)
                {
                    case 0: style = new Style(); break;
                    case 1: style = style with { Bold = true }; break;
                    case 2: style = style with { Dim = true }; break;
                    case 3: style = style with { Italic = true }; break;
                    case 4: style = style with { Underline = true }; break;
                    case 9: style = style with { Strike = true }; break;
                    case 22: style = style with { Bold = false, Dim = false }; break;
                    case 23: style = style with { Italic = false }; break;
                    case 24: style = style with { Underline = false }; break;
                    case 29: style = style with { Strike = false }; break;
                    case >= 30 and <= 37: style = style with { Fg = Base(code - 30, false) }; break;
                    case 39: style = style with { Fg = null }; break;
                    case >= 90 and <= 97: style = style with { Fg = Base(code - 90, true) }; break;
                    case 38 or 48:
                    {
                        Color? color;
                        if (k + 2 < codes.Length && codes[k + 1] == 5)
                        {
                            color = Color256(codes[k + 2]);
                            k += 2;
                        }
                        else if (k + 4 < codes.Length && codes[k + 1] == 2)
                        {
                            color = Rgb(codes[k + 2], codes[k + 3], codes[k + 4]);
                            k += 4;
                        }
                        else
                        {
                            color = null;
                            k = codes.Length;
                        }
                        // Background colours are not drawn: a Run cannot have one in WinUI.
                        if (color is { } c && code == 38) style = style with { Fg = c };
                        break;
                    }
                }
            }
        }

        /// Black and white become the default text colour, so that they stay readable on both themes.
        Color? Base(int index, bool bright)
        {
            if (bright && index == 0) return Grey(dark);
            var hex = (dark ? DarkColours : LightColours)[index];
            return hex == 0 ? null : Rgb(hex);
        }

        Color? Color256(int index)
        {
            var n = Math.Clamp(index, 0, 255);
            if (n < 8) return Base(n, false);
            if (n < 16) return Base(n - 8, true);
            if (n < 232)
            {
                var m = n - 16;
                return Rgb(CubeLevels[m / 36], CubeLevels[m / 6 % 6], CubeLevels[m % 6]);
            }
            var grey = 8 + 10 * (n - 232);
            return Rgb(grey, grey, grey);
        }

        void Newline()
        {
            Flush();
            Runs.Add(("\n", new Style()));
            lineStart = Runs.Count;
        }

        /// Rewrites the current line: what it had is removed.
        void CarriageReturn()
        {
            Flush();
            if (Runs.Count > lineStart) Runs.RemoveRange(lineStart, Runs.Count - lineStart);
        }
    }
}
