using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Text;
using Windows.UI;
using Windows.UI.Text;

namespace PowerScope.Card;

internal enum Weight : ushort
{
    Regular = 400,
    Medium = 500,
    Semibold = 600,
    Bold = 700,
}

/// <summary>One text style: the Mac's SwiftUI font, in Windows' system typeface.</summary>
internal readonly record struct TextStyle(float Size, Weight Weight = Weight.Regular, float Tracking = 0, bool Tabular = false)
{
    public TextStyle Digits => this with { Tabular = true };
}

/// <summary>
/// Text layouts for the card, cached per device. The Mac app draws in SF Pro (and SF Pro Rounded for
/// numbers); Windows draws the same sizes and weights in Segoe UI Variable, Windows' own system font,
/// using its optical size for each point size. Lines are spaced like SF Pro (ascent 0.952 em, height
/// 1.193 em) so every row sits where it sits on the Mac.
/// </summary>
internal sealed class Text
{
    private readonly ICanvasResourceCreator _device;
    private readonly Dictionary<Key, CanvasTextLayout> _cache = [];
    private readonly Dictionary<(float, Weight), CanvasTextFormat> _formats = [];

    public Text(ICanvasResourceCreator device) => _device = device;

    public const float LineHeightEm = 1.193f;
    public const float AscentEm = 0.952f;

    private readonly record struct Key(string Text, TextStyle Style, float Width, bool Wrap, CanvasHorizontalAlignment Align);

    public CanvasTextLayout Layout(string text, TextStyle style, float width = 10000, bool wrap = false,
        CanvasHorizontalAlignment align = CanvasHorizontalAlignment.Left)
    {
        var key = new Key(text, style, wrap ? width : 10000, wrap, align);
        if (_cache.TryGetValue(key, out var layout))
        {
            return layout;
        }
        if (_cache.Count > 600)
        {
            foreach (var l in _cache.Values)
            {
                l.Dispose();
            }
            _cache.Clear();
        }
        var format = Format(style.Size, style.Weight);
        layout = new CanvasTextLayout(_device, text, format, key.Width, 10000)
        {
            WordWrapping = wrap ? CanvasWordWrapping.Wrap : CanvasWordWrapping.NoWrap,
            HorizontalAlignment = align,
        };
        if (style.Tracking != 0 && text.Length > 0)
        {
            layout.SetCharacterSpacing(0, text.Length, 0, style.Tracking, 0);
        }
        if (style.Tabular && text.Length > 0)
        {
            var typography = new CanvasTypography();
            typography.AddFeature(CanvasTypographyFeatureName.TabularFigures, 1);
            layout.SetTypography(0, text.Length, typography);
        }
        _cache[key] = layout;
        return layout;
    }

    private CanvasTextFormat Format(float size, Weight weight)
    {
        if (_formats.TryGetValue((size, weight), out var f))
        {
            return f;
        }
        f = new CanvasTextFormat
        {
            FontFamily = size < 11.5f ? "Segoe UI Variable Small" : size < 19f ? "Segoe UI Variable Text" : "Segoe UI Variable Display",
            FontSize = size,
            FontWeight = new FontWeight((ushort)weight),
            LineSpacingMode = CanvasLineSpacingMode.Uniform,
            LineSpacing = size * LineHeightEm,
            LineSpacingBaseline = size * AscentEm,
            Options = CanvasDrawTextOptions.EnableColorFont,
        };
        _formats[(size, weight)] = f;
        return f;
    }

    /// <summary>Width of one line of text, trailing spaces included.</summary>
    public float Width(string text, TextStyle style) =>
        (float)Layout(text, style).LayoutBoundsIncludingTrailingWhitespace.Width;

    /// <summary>Height of a single line in this style (SwiftUI's line box for SF Pro).</summary>
    public static float LineHeight(TextStyle style) => style.Size * LineHeightEm;

    /// <summary>Distance from a line's top to its baseline.</summary>
    public static float Baseline(TextStyle style) => style.Size * AscentEm;

    /// <summary>Height of a wrapped block.</summary>
    public float Height(string text, TextStyle style, float width)
    {
        var layout = Layout(text, style, width, wrap: true);
        return layout.LineCount * LineHeight(style);
    }

    public void Draw(CanvasDrawingSession? ds, string text, TextStyle style, float x, float y, Color color)
    {
        if (ds is null || text.Length == 0)
        {
            return;
        }
        ds.DrawTextLayout(Layout(text, style), x, y, color);
    }

    public void DrawWrapped(CanvasDrawingSession? ds, string text, TextStyle style, float x, float y, float width, Color color,
        CanvasHorizontalAlignment align = CanvasHorizontalAlignment.Left)
    {
        if (ds is null || text.Length == 0)
        {
            return;
        }
        ds.DrawTextLayout(Layout(text, style, width, wrap: true, align), x, y, color);
    }

    /// <summary>
    /// SwiftUI's <c>.lineLimit(1).minimumScaleFactor(f)</c>: the style shrunk just enough to fit, down to f.
    /// </summary>
    public TextStyle Fit(string text, TextStyle style, float width, float minimumScale)
    {
        float w = Width(text, style);
        if (w <= width || w <= 0)
        {
            return style;
        }
        float scale = Math.Max(minimumScale, width / w);
        return style with { Size = MathF.Floor(style.Size * scale * 2) / 2 };
    }

    /// <summary>"Long name tru…": cut with an ellipsis to fit one line.</summary>
    public string Truncate(string text, TextStyle style, float width)
    {
        if (Width(text, style) <= width)
        {
            return text;
        }
        for (int n = text.Length - 1; n > 0; n--)
        {
            string candidate = text[..n].TrimEnd() + "…";
            if (Width(candidate, style) <= width)
            {
                return candidate;
            }
        }
        return "…";
    }
}
