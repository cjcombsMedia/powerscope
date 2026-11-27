using System.Globalization;

namespace PowerScope.Core.Model;

/// <summary>Number formatting, identical to the Mac app's Format.</summary>
public static class Format
{
    public const string Minus = "−";
    private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

    /// <summary>"7.1", "22.3", "140". No unit.</summary>
    public static string Watts(double w)
    {
        double a = Math.Abs(w);
        return a >= 100 ? Math.Round(a).ToString("0", Inv) : a.ToString("0.0", Inv);
    }

    /// <summary>Adapter ratings: "70", "7.5".</summary>
    public static string Rating(double w) => Math.Round(w) == w ? w.ToString("0", Inv) : w.ToString("0.0", Inv);

    /// <summary>"+40.1" / "−15.1". Idle shows "0.0" with no sign.</summary>
    public static string SignedWatts(double w) =>
        Math.Abs(w) < 0.05 ? "0.0" : (w > 0 ? "+" : Minus) + Watts(w);

    /// <summary>(value, unit): "52" "min", or "1:42" "h".</summary>
    public static (string Value, string Unit) Duration(int minutes) =>
        minutes < 60
            ? (minutes.ToString(Inv), "min")
            : (string.Create(Inv, $"{minutes / 60}:{minutes % 60:00}"), "h");

    /// <summary>"1 h 42 min" for sentences.</summary>
    public static string DurationPhrase(int minutes)
    {
        int h = minutes / 60, m = minutes % 60;
        if (h == 0)
        {
            return string.Create(Inv, $"{m} min");
        }
        return m == 0 ? string.Create(Inv, $"{h} h") : string.Create(Inv, $"{h} h {m} min");
    }

    /// <summary>"5 V", "15 V", "4.75 V".</summary>
    public static string Volts(double v) => Trimmed(v) + " V";

    /// <summary>"1.5 A", "3 A", "3.25 A".</summary>
    public static string Amps(double a) => Trimmed(a) + " A";

    /// <summary>One decimal, invariant culture.</summary>
    public static string OneDecimal(double v) => v.ToString("0.0", Inv);

    /// <summary>A whole number with no separators, as the Mac prints capacities: "6362".</summary>
    public static string Whole(long v) => v.ToString(Inv);

    private static string Trimmed(double value)
    {
        string s = value.ToString("0.00", Inv).TrimEnd('0');
        return s.EndsWith('.') ? s[..^1] : s;
    }
}
