namespace PowerScope.Core.Model;

/// <summary>
/// Charge-level colors, used by the tray battery and the gauge.
/// Green above <see cref="GreenAbove"/>, red below <see cref="RedBelow"/>, yellow from one to the other.
/// </summary>
public readonly record struct ChargeColors(double GreenAbove, double RedBelow)
{
    public static ChargeColors Standard { get; } = new(50, 20);
    public const double GreenMin = 25, GreenMax = 90;
    public const double RedMin = 5, RedMax = 45;
    public const double MinimumGap = 5;

    public ChargeLevel Level(double percent) =>
        percent > GreenAbove ? ChargeLevel.High : percent < RedBelow ? ChargeLevel.Low : ChargeLevel.Medium;

    /// <summary>Moves the green threshold, keeping it at least <see cref="MinimumGap"/> above red.</summary>
    public ChargeColors WithGreenAbove(double value)
    {
        double green = Math.Clamp(value, GreenMin, GreenMax);
        double red = Math.Min(RedBelow, green - MinimumGap);
        return new ChargeColors(green, red);
    }

    /// <summary>Moves the red threshold, keeping it at least <see cref="MinimumGap"/> below green.</summary>
    public ChargeColors WithRedBelow(double value)
    {
        double red = Math.Clamp(value, RedMin, RedMax);
        double green = Math.Max(GreenAbove, red + MinimumGap);
        return new ChargeColors(green, red);
    }
}

public enum ChargeLevel
{
    High,
    Medium,
    Low,
}
