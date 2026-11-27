using System.Numerics;
using PowerScope.Core.Model;
using Windows.UI;

namespace PowerScope.Card;

/// <summary>
/// The Mac app's colors: its Palette, the macOS system green, yellow and red for each appearance, and
/// the label colors SwiftUI's .primary, .secondary and .tertiary resolve to.
/// </summary>
internal sealed class Theme
{
    public static readonly Theme Dark = new(true);
    public static readonly Theme Light = new(false);

    private Theme(bool dark)
    {
        IsDark = dark;
        Ink = dark ? Colors(255, 255, 255) : Colors(0, 0, 0);
        Primary = WithAlpha(Ink, 0.85);
        Secondary = WithAlpha(Ink, dark ? 0.55 : 0.50);
        Tertiary = WithAlpha(Ink, dark ? 0.25 : 0.26);
        Green = dark ? Colors(48, 209, 88) : Colors(52, 199, 89);
        Yellow = dark ? Colors(255, 214, 10) : Colors(255, 204, 0);
        Red = dark ? Colors(255, 69, 58) : Colors(255, 59, 48);
    }

    public bool IsDark { get; }
    /// <summary>Color.primary at full strength, for tints like Color.primary.opacity(0.08).</summary>
    public Color Ink { get; }
    public Color Primary { get; }
    public Color Secondary { get; }
    public Color Tertiary { get; }
    public Color Green { get; }
    public Color Yellow { get; }
    public Color Red { get; }

    // Palette (shared by the Mac and iPhone apps)
    public static readonly Color Inflow = Rgb(0.16, 0.78, 0.76);
    public static readonly Color SystemBlue = Rgb(0.38, 0.55, 1.0);
    public static readonly Color Discharge = Rgb(1.0, 0.58, 0.18);
    public static readonly Color Charger = Rgb(1.0, 0.78, 0.16);
    public static readonly Color Time = Rgb(0.69, 0.49, 1.0);
    public static readonly Color Accessory = Rgb(0.62, 0.45, 1.0);
    public static readonly Color HealthPink = Rgb(1, 0.35, 0.5);
    public static readonly Color Accent = Colors(0xF7, 0xCA, 0x53);

    /// <summary>Palette.charge: the system green.</summary>
    public Color Charge => Green;

    public Color Level(ChargeLevel level) => level switch
    {
        ChargeLevel.High => Green,
        ChargeLevel.Medium => Yellow,
        _ => Red,
    };

    public Color Ink_(double opacity) => WithAlpha(Ink, opacity);

    public static Color Rgb(double r, double g, double b, double a = 1) =>
        Color.FromArgb((byte)Math.Round(a * 255), (byte)Math.Round(r * 255), (byte)Math.Round(g * 255), (byte)Math.Round(b * 255));

    public static Color Colors(byte r, byte g, byte b) => Color.FromArgb(255, r, g, b);

    public static Color Grey(double white, double alpha = 1) => Rgb(white, white, white, alpha);

    public static Color WithAlpha(Color c, double opacity) =>
        Color.FromArgb((byte)Math.Round(Math.Clamp(c.A * opacity, 0, 255)), c.R, c.G, c.B);

    /// <summary>A color between two others.</summary>
    public static Color Mix(Color a, Color b, double t)
    {
        t = Math.Clamp(t, 0, 1);
        return Color.FromArgb(
            (byte)Math.Round(a.A + (b.A - a.A) * t),
            (byte)Math.Round(a.R + (b.R - a.R) * t),
            (byte)Math.Round(a.G + (b.G - a.G) * t),
            (byte)Math.Round(a.B + (b.B - a.B) * t));
    }

    /// <summary>SwiftUI's <c>color.gradient</c>: a touch lighter at the top, the color itself at the bottom.</summary>
    public static (Color Top, Color Bottom) Gradient(Color c) => (Mix(c, Color.FromArgb(c.A, 255, 255, 255), 0.18), c);

    public static Vector4 ToVector(Color c) => new(c.R / 255f, c.G / 255f, c.B / 255f, c.A / 255f);
}
