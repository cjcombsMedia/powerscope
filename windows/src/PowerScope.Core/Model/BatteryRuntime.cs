namespace PowerScope.Core.Model;

/// <summary>
/// How long the battery lasts before it's nearly flat, from what the PC is drawing right now.
/// Energy left above the floor is the full-charge energy times the charge above 5%. On battery the draw
/// is what the battery supplies; on the adapter it's what the PC uses, which is what the battery would
/// supply if the cable came out. Each app's share says how many minutes closing it would give back.
/// </summary>
public sealed class BatteryRuntime
{
    public const double LowPercent = 5.0;

    private BatteryRuntime(bool onBattery, double remainingWh, double drawW)
    {
        OnBattery = onBattery;
        RemainingWh = remainingWh;
        DrawW = drawW;
    }

    public bool OnBattery { get; }
    /// <summary>Watt-hours left above the floor.</summary>
    public double RemainingWh { get; }
    /// <summary>Watts the battery supplies now, or would if unplugged.</summary>
    public double DrawW { get; }

    public static BatteryRuntime? From(PowerSnapshot r)
    {
        ArgumentNullException.ThrowIfNull(r);
        if (!r.HasBattery || r.ChargePercent is not double percent || r.FullChargeCapacity is not int full || full <= 0
            || r.ExternalConnected is not bool external)
        {
            return null;
        }
        double draw;
        if (external)
        {
            if (r.SystemLoadW is not double system)
            {
                return null;
            }
            draw = system;
        }
        else
        {
            if (r.BatteryW is not double w)
            {
                return null;
            }
            draw = -w;
        }
        if (draw <= PowerSnapshot.IdleWatts)
        {
            return null;
        }
        // Windows reports the full-charge capacity in mWh already, so no voltage is needed.
        double remaining = full / 1000.0 * Math.Max(0, percent - LowPercent) / 100;
        return new BatteryRuntime(!external, remaining, draw);
    }

    public bool IsBelowFloor => RemainingWh <= 0;

    public int MinutesToLow => Math.Max(0, (int)Math.Round(RemainingWh / DrawW * 60, MidpointRounding.AwayFromZero));

    /// <summary>
    /// Minutes gained if <paramref name="watts"/> of draw went away. Null when the share is too small to
    /// matter or too large to be believed (an app can't account for nearly the whole machine).
    /// </summary>
    public int? MinutesSaved(double watts)
    {
        if (watts < 0.1 || watts >= DrawW * 0.9)
        {
            return null;
        }
        double gained = (RemainingWh / (DrawW - watts) - RemainingWh / DrawW) * 60;
        return gained >= 0.5 ? (int)Math.Round(gained, MidpointRounding.AwayFromZero) : null;
    }
}
