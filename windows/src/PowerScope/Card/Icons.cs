using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Brushes;
using Microsoft.Graphics.Canvas.Geometry;
using Microsoft.Graphics.Canvas.Text;
using Windows.UI;

namespace PowerScope.Card;

/// <summary>The SF Symbols the Mac card uses, by meaning.</summary>
internal enum Icon
{
    Plug,
    Laptop,
    Battery0,
    Battery25,
    Battery50,
    Battery75,
    Battery100,
    BatteryBolt,
    Bolt,
    Hourglass,
    Gear,
    Gears,
    Cycle,
    Heart,
    Thermometer,
    ArrowDownCircle,
    ArrowUpCircle,
    Warning,
    EllipsisCircle,
    Ellipsis,
    Cable,
    Phone,
    ClockArrows,
    Palette,
    Taskbar,
    Wand,
    Power,
}

/// <summary>
/// The card's symbols. Where Windows' own icon font (Segoe Fluent Icons) has the same symbol it's used;
/// the rest (plug, battery levels, bolt, hourglass, thermometer, filled circles) are drawn to match the
/// SF Symbols on the Mac. Sizes are the SwiftUI font size the Mac gives the symbol.
/// </summary>
internal sealed class Icons(ICanvasResourceCreator device)
{
    private const string FluentFont = "Segoe Fluent Icons";
    private readonly Dictionary<(Icon, float), CanvasGeometry> _geometry = [];
    private readonly Dictionary<float, CanvasTextFormat> _fluent = [];
    private readonly Dictionary<(char, float), CanvasTextLayout> _glyphs = [];
    private readonly Dictionary<(Color, Color), CanvasLinearGradientBrush> _brushes = [];

    /// <summary>Width the symbol takes at this size, for laying out a row.</summary>
    public static float Width(Icon icon, float size) => icon switch
    {
        Icon.Plug => size * 1.22f,
        Icon.Laptop => size * 1.3f,
        Icon.Battery0 or Icon.Battery25 or Icon.Battery50 or Icon.Battery75 or Icon.Battery100 or Icon.BatteryBolt => size * 1.42f,
        Icon.Hourglass => size * 0.7f,
        Icon.Thermometer => size * 0.62f,
        Icon.Bolt => size * 0.72f,
        Icon.Gears => size * 1.2f,
        Icon.Taskbar => size * 1.25f,
        _ => size * 1.05f,
    };

    /// <summary>Draws the symbol centered on (cx, cy) in one color.</summary>
    public void Draw(CanvasDrawingSession? ds, Icon icon, float cx, float cy, float size, Color color) =>
        Draw(ds, icon, cx, cy, size, color, color);

    /// <summary>Draws the symbol filled with a top-to-bottom gradient (SwiftUI's <c>tint.gradient</c>).</summary>
    public void Draw(CanvasDrawingSession? ds, Icon icon, float cx, float cy, float size, Color top, Color bottom)
    {
        if (ds is null || top.A == 0)
        {
            return;
        }
        if (!_brushes.TryGetValue((top, bottom), out var brush) || brush.Device != ds.Device)
        {
            brush = new CanvasLinearGradientBrush(ds, top, bottom);
            if (_brushes.Count > 64)
            {
                _brushes.Clear();
            }
            _brushes[(top, bottom)] = brush;
        }
        brush.StartPoint = new Vector2(cx, cy - size * 0.55f);
        brush.EndPoint = new Vector2(cx, cy + size * 0.55f);
        if (Glyph(icon) is char glyph)
        {
            if (!_glyphs.TryGetValue((glyph, size), out var layout))
            {
                layout = new CanvasTextLayout(ds, glyph.ToString(), Fluent(size), 1000, 1000);
                _glyphs[(glyph, size)] = layout;
            }
            var b = layout.DrawBounds;
            ds.DrawTextLayout(layout, cx - (float)(b.X + b.Width / 2), cy - (float)(b.Y + b.Height / 2), brush);
            return;
        }
        if (icon == Icon.Gears)
        {
            Draw(ds, Icon.Gear, cx - size * 0.2f, cy - size * 0.18f, size * 0.82f, top, bottom);
            Draw(ds, Icon.Gear, cx + size * 0.34f, cy + size * 0.28f, size * 0.55f, top, bottom);
            return;
        }
        var geometry = Geometry(icon, size);
        ds.FillGeometry(geometry, cx, cy, brush);
    }

    private CanvasTextFormat Fluent(float size)
    {
        if (!_fluent.TryGetValue(size, out var format))
        {
            format = new CanvasTextFormat { FontFamily = FluentFont, FontSize = size * 1.08f };
            _fluent[size] = format;
        }
        return format;
    }

    private static char? Glyph(Icon icon) => icon switch
    {
        Icon.Laptop => '',        // DeviceLaptopNoPic
        Icon.Gear => '',          // SettingsSolid
        Icon.Cycle => '',         // Sync
        Icon.Heart => '',         // HeartFill
        Icon.Cable => '',         // USB
        Icon.Phone => '',         // CellPhone
        Icon.ClockArrows => '',   // Refresh
        Icon.Palette => '',       // Color
        Icon.Power => '',         // PowerButton
        _ => null,
    };

    /// <summary>The drawn symbols, centered on the origin, built once per size.</summary>
    private CanvasGeometry Geometry(Icon icon, float s)
    {
        if (_geometry.TryGetValue((icon, s), out var g))
        {
            return g;
        }
        g = icon switch
        {
            Icon.Plug => Plug(s),
            Icon.Battery0 => Battery(s, 0, bolt: false),
            Icon.Battery25 => Battery(s, 0.25f, bolt: false),
            Icon.Battery50 => Battery(s, 0.5f, bolt: false),
            Icon.Battery75 => Battery(s, 0.75f, bolt: false),
            Icon.Battery100 => Battery(s, 1, bolt: false),
            Icon.BatteryBolt => Battery(s, 1, bolt: true),
            Icon.Bolt => Bolt(s, s * 0.62f, s * 0.98f),
            Icon.Hourglass => Hourglass(s),
            Icon.Thermometer => Thermometer(s),
            Icon.ArrowDownCircle => ArrowCircle(s, down: true),
            Icon.ArrowUpCircle => ArrowCircle(s, down: false),
            Icon.Warning => Warning(s),
            Icon.EllipsisCircle => EllipsisCircle(s),
            Icon.Ellipsis => Dots(s, s * 0.11f),
            Icon.Taskbar => Taskbar(s),
            Icon.Wand => Wand(s),
            _ => CanvasGeometry.CreateCircle(device, 0, 0, s * 0.4f),
        };
        _geometry[(icon, s)] = g;
        return g;
    }

    /// <summary>A power plug lying on its side, cord to the left and prongs to the right (powerplug.fill).</summary>
    private CanvasGeometry Plug(float s)
    {
        float u = s / 16f;
        var cord = CanvasGeometry.CreateRoundedRectangle(device, -9.8f * u, -1.3f * u, 5.5f * u, 2.6f * u, 1.1f * u, 1.1f * u);
        var head = CanvasGeometry.CreateRoundedRectangle(device, -5.2f * u, -5.0f * u, 8.6f * u, 10f * u, 3.2f * u, 3.2f * u);
        var neck = CanvasGeometry.CreateRectangle(device, -5.6f * u, -2.6f * u, 2f * u, 5.2f * u);
        var top = CanvasGeometry.CreateRoundedRectangle(device, 2.8f * u, -3.4f * u, 7.0f * u, 2.2f * u, 1.0f * u, 1.0f * u);
        var bottom = CanvasGeometry.CreateRoundedRectangle(device, 2.8f * u, 1.2f * u, 7.0f * u, 2.2f * u, 1.0f * u, 1.0f * u);
        return Union(cord, head, neck, top, bottom);
    }

    /// <summary>battery.N percent: an outline with a fill, optionally battery.100percent.bolt.</summary>
    private CanvasGeometry Battery(float s, float level, bool bolt)
    {
        float w = s * 1.26f, h = s * 0.66f, line = Math.Max(1f, s * 0.085f);
        float x = -s * 0.71f, y = -h / 2;
        var outer = CanvasGeometry.CreateRoundedRectangle(device, x, y, w, h, h * 0.3f, h * 0.3f);
        var inner = CanvasGeometry.CreateRoundedRectangle(device, x + line, y + line, w - 2 * line, h - 2 * line, h * 0.22f, h * 0.22f);
        var shell = outer.CombineWith(inner, Matrix3x2.Identity, CanvasGeometryCombine.Exclude);
        var cap = CanvasGeometry.CreateRoundedRectangle(device, x + w + s * 0.05f, -h * 0.2f, s * 0.08f, h * 0.4f, s * 0.04f, s * 0.04f);
        var g = shell.CombineWith(cap, Matrix3x2.Identity, CanvasGeometryCombine.Union);
        if (level > 0)
        {
            float pad = line + s * 0.07f;
            float fw = (w - 2 * pad) * level;
            var fill = CanvasGeometry.CreateRoundedRectangle(device, x + pad, y + pad, Math.Max(fw, s * 0.08f), h - 2 * pad, h * 0.12f, h * 0.12f);
            g = g.CombineWith(fill, Matrix3x2.Identity, CanvasGeometryCombine.Union);
        }
        if (bolt)
        {
            var mark = Bolt(s * 0.55f, s * 0.5f, s * 0.78f, x + w / 2, 0);
            var halo = mark.Stroke(s * 0.14f, new CanvasStrokeStyle { LineJoin = CanvasLineJoin.Round }).CombineWith(mark, Matrix3x2.Identity, CanvasGeometryCombine.Union);
            g = g.CombineWith(halo, Matrix3x2.Identity, CanvasGeometryCombine.Exclude).CombineWith(mark, Matrix3x2.Identity, CanvasGeometryCombine.Union);
        }
        return g;
    }

    /// <summary>The bolt: the same six points as the Mac's menu bar glyph and the app icon.</summary>
    private CanvasGeometry Bolt(float s, float w, float h, float cx = 0, float cy = 0)
    {
        (float X, float Y)[] unit = [(0.64f, 0f), (0.05f, 0.57f), (0.45f, 0.57f), (0.34f, 1f), (0.95f, 0.41f), (0.55f, 0.41f)];
        var points = unit.Select(p => new Vector2(cx - w / 2 + p.X * w, cy - h / 2 + p.Y * h)).ToArray();
        var polygon = CanvasGeometry.CreatePolygon(device, points);
        // Round the needle points a little, as SF's bolt.fill does.
        return polygon.CombineWith(polygon.Stroke(s * 0.06f, new CanvasStrokeStyle { LineJoin = CanvasLineJoin.Round }),
            Matrix3x2.Identity, CanvasGeometryCombine.Union);
    }

    private CanvasGeometry Hourglass(float s)
    {
        float w = s * 0.62f, h = s * 0.96f, bar = s * 0.1f;
        var top = CanvasGeometry.CreateRoundedRectangle(device, -w / 2, -h / 2, w, bar, bar / 2, bar / 2);
        var bottom = CanvasGeometry.CreateRoundedRectangle(device, -w / 2, h / 2 - bar, w, bar, bar / 2, bar / 2);
        float gw = w * 0.4f;
        var glass = CanvasGeometry.CreatePolygon(device,
        [
            new(-gw, -h / 2 + bar), new(gw, -h / 2 + bar), new(s * 0.05f, 0), new(gw, h / 2 - bar),
            new(-gw, h / 2 - bar), new(-s * 0.05f, 0),
        ]);
        return Union(top, bottom, glass);
    }

    private CanvasGeometry Thermometer(float s)
    {
        float stemW = s * 0.3f, line = s * 0.075f;
        var stemOuter = CanvasGeometry.CreateRoundedRectangle(device, -stemW / 2, -s * 0.5f, stemW, s * 0.72f, stemW / 2, stemW / 2);
        var stemInner = CanvasGeometry.CreateRoundedRectangle(device, -stemW / 2 + line, -s * 0.5f + line, stemW - 2 * line, s * 0.72f, stemW / 2 - line, stemW / 2 - line);
        var bulbOuter = CanvasGeometry.CreateCircle(device, 0, s * 0.27f, s * 0.24f);
        var bulbInner = CanvasGeometry.CreateCircle(device, 0, s * 0.27f, s * 0.24f - line);
        var shell = Union(stemOuter, bulbOuter).CombineWith(Union(stemInner, bulbInner), Matrix3x2.Identity, CanvasGeometryCombine.Exclude);
        var mercury = Union(CanvasGeometry.CreateCircle(device, 0, s * 0.27f, s * 0.14f),
            CanvasGeometry.CreateRoundedRectangle(device, -s * 0.05f, -s * 0.12f, s * 0.1f, s * 0.4f, s * 0.05f, s * 0.05f));
        return Union(shell, mercury);
    }

    private CanvasGeometry ArrowCircle(float s, bool down)
    {
        float r = s * 0.5f;
        var circle = CanvasGeometry.CreateCircle(device, 0, 0, r);
        float d = down ? 1 : -1;
        using var pb = new CanvasPathBuilder(device);
        pb.BeginFigure(0, -r * 0.5f * d);
        pb.AddLine(0, r * 0.45f * d);
        pb.EndFigure(CanvasFigureLoop.Open);
        pb.BeginFigure(-r * 0.38f, r * 0.08f * d);
        pb.AddLine(0, r * 0.48f * d);
        pb.AddLine(r * 0.38f, r * 0.08f * d);
        pb.EndFigure(CanvasFigureLoop.Open);
        var arrow = CanvasGeometry.CreatePath(pb).Stroke(s * 0.13f,
            new CanvasStrokeStyle { StartCap = CanvasCapStyle.Round, EndCap = CanvasCapStyle.Round, LineJoin = CanvasLineJoin.Round });
        return circle.CombineWith(arrow, Matrix3x2.Identity, CanvasGeometryCombine.Exclude);
    }

    private CanvasGeometry Warning(float s)
    {
        float h = s * 0.9f, w = s * 1.0f;
        var tri = CanvasGeometry.CreatePolygon(device, [new(0, -h / 2), new(w / 2, h / 2), new(-w / 2, h / 2)]);
        var rounded = tri.CombineWith(tri.Stroke(s * 0.14f, new CanvasStrokeStyle { LineJoin = CanvasLineJoin.Round }), Matrix3x2.Identity, CanvasGeometryCombine.Union);
        var bar = CanvasGeometry.CreateRoundedRectangle(device, -s * 0.055f, -h * 0.15f, s * 0.11f, h * 0.4f, s * 0.05f, s * 0.05f);
        var dot = CanvasGeometry.CreateCircle(device, 0, h * 0.36f, s * 0.07f);
        return rounded.CombineWith(Union(bar, dot), Matrix3x2.Identity, CanvasGeometryCombine.Exclude);
    }

    private CanvasGeometry EllipsisCircle(float s) =>
        CanvasGeometry.CreateCircle(device, 0, 0, s * 0.5f).CombineWith(Dots(s, s * 0.075f), Matrix3x2.Identity, CanvasGeometryCombine.Exclude);

    private CanvasGeometry Dots(float s, float r) => Union(
        CanvasGeometry.CreateCircle(device, -s * 0.26f, 0, r),
        CanvasGeometry.CreateCircle(device, 0, 0, r),
        CanvasGeometry.CreateCircle(device, s * 0.26f, 0, r));

    /// <summary>The Windows taskbar, in place of the Mac's menubar.rectangle.</summary>
    private CanvasGeometry Taskbar(float s)
    {
        float w = s * 1.2f, h = s * 0.9f, line = s * 0.09f;
        var outer = CanvasGeometry.CreateRoundedRectangle(device, -w / 2, -h / 2, w, h, s * 0.18f, s * 0.18f);
        var inner = CanvasGeometry.CreateRoundedRectangle(device, -w / 2 + line, -h / 2 + line, w - 2 * line, h - 2 * line, s * 0.1f, s * 0.1f);
        var bar = CanvasGeometry.CreateRectangle(device, -w / 2, h / 2 - s * 0.26f, w, s * 0.09f);
        var dot = CanvasGeometry.CreateRoundedRectangle(device, w / 2 - s * 0.38f, h / 2 - s * 0.2f, s * 0.18f, s * 0.06f, s * 0.03f, s * 0.03f);
        return Union(outer.CombineWith(inner, Matrix3x2.Identity, CanvasGeometryCombine.Exclude), bar, dot);
    }

    private CanvasGeometry Wand(float s)
    {
        using var pb = new CanvasPathBuilder(device);
        pb.BeginFigure(-s * 0.42f, s * 0.42f);
        pb.AddLine(s * 0.12f, -s * 0.12f);
        pb.EndFigure(CanvasFigureLoop.Open);
        var stick = CanvasGeometry.CreatePath(pb).Stroke(s * 0.13f, new CanvasStrokeStyle { StartCap = CanvasCapStyle.Round, EndCap = CanvasCapStyle.Round });
        return Union(stick, Star(s * 0.28f, -s * 0.3f, s * 0.2f), Star(-s * 0.18f, -s * 0.32f, s * 0.12f), Star(s * 0.36f, s * 0.14f, s * 0.12f));
    }

    private CanvasGeometry Star(float cx, float cy, float r)
    {
        var pts = new Vector2[8];
        for (int i = 0; i < 8; i++)
        {
            double a = Math.PI / 4 * i - Math.PI / 2;
            float rr = i % 2 == 0 ? r : r * 0.32f;
            pts[i] = new Vector2(cx + (float)Math.Cos(a) * rr, cy + (float)Math.Sin(a) * rr);
        }
        return CanvasGeometry.CreatePolygon(device, pts);
    }

    private static CanvasGeometry Union(CanvasGeometry first, params CanvasGeometry[] rest)
    {
        var g = first;
        foreach (var next in rest)
        {
            g = g.CombineWith(next, Matrix3x2.Identity, CanvasGeometryCombine.Union);
        }
        return g;
    }
}
