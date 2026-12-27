using System.Text.RegularExpressions;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;

namespace ClaudeCollection.Views;

/// The plan the user approves, readable without the web page: titles, lists, bold, code. Anything else stays as it is written, so nothing is hidden.
static partial class MarkdownBlock
{
    static readonly FontFamily mono = new("Cascadia Mono, Consolas");

    [GeneratedRegex(@"\*\*(.+?)\*\*|`([^`]+)`")] private static partial Regex Marks();
    [GeneratedRegex(@"^(\s*)([-*+]|\d+[.)])\s+(.*)$")] private static partial Regex Item();
    [GeneratedRegex(@"^(#{1,6})\s+(.*)$")] private static partial Regex Heading();

    public static RichTextBlock Show(string source)
    {
        var block = new RichTextBlock { TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, FontSize = 14 };
        var isCode = false;
        foreach (var line in source.ReplaceLineEndings("\n").Split('\n'))
        {
            var paragraph = new Paragraph { Margin = new Thickness(0, 0, 0, 4) };
            if (line.TrimStart().StartsWith("```")) { isCode = !isCode; continue; }
            if (isCode)
            {
                paragraph.Margin = new Thickness(12, 0, 0, 0);
                paragraph.Inlines.Add(new Run { Text = line, FontFamily = mono, FontSize = 12.5 });
            }
            else if (line.Trim() == "") continue;
            else if (Heading().Match(line) is { Success: true } heading)
            {
                paragraph.FontSize = heading.Groups[1].Length switch { 1 => 19, 2 => 17, _ => 15 };
                paragraph.FontWeight = FontWeights.SemiBold;
                paragraph.Margin = new Thickness(0, 8, 0, 4);
                Fill(paragraph, heading.Groups[2].Value);
            }
            else if (Item().Match(line) is { Success: true } item)
            {
                var sign = item.Groups[2].Value;
                paragraph.Margin = new Thickness(18 + item.Groups[1].Length * 8, 0, 0, 3);
                paragraph.TextIndent = -16;
                Fill(paragraph, (char.IsDigit(sign[0]) ? sign : "•") + "  " + item.Groups[3].Value);
            }
            else Fill(paragraph, line);
            block.Blocks.Add(paragraph);
        }
        return block;
    }

    static void Fill(Paragraph paragraph, string text)
    {
        var done = 0;
        foreach (Match mark in Marks().Matches(text))
        {
            if (mark.Index > done) paragraph.Inlines.Add(new Run { Text = text[done..mark.Index] });
            paragraph.Inlines.Add(mark.Groups[1].Success ? new Run { Text = mark.Groups[1].Value, FontWeight = FontWeights.SemiBold } : new Run { Text = mark.Groups[2].Value, FontFamily = mono });
            done = mark.Index + mark.Length;
        }
        if (done < text.Length) paragraph.Inlines.Add(new Run { Text = text[done..] });
    }
}
