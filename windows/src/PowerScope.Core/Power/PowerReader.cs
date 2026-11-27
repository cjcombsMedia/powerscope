using PowerScope.Core.Model;

namespace PowerScope.Core.Power;

/// <summary>
/// Every Windows power read in one place, the counterpart of the Mac app's PowerReader. Each value comes
/// from the most direct source Windows has, and stays null when this PC doesn't report it:
///
///   Charge %, plugged in, time left    GetSystemPowerStatus (what the Windows battery icon shows)
///   Battery watts (+ in, − out), volts, IOCTL_BATTERY_QUERY_STATUS / _INFORMATION on each battery
///   capacities (mWh), cycles, temp
///   System watts on battery            the battery's discharge rate (the battery is the only supply)
///   CPU package watts                  the Energy Meter counters (RAPL), when the processor has them
///
/// Windows has no public API for the adapter's input power, its rating, or which port is charging,
/// so those stay empty and the card says so.
/// </summary>
public static class PowerReader
{
    public static PowerSnapshot Read() => Read(DateTimeOffset.Now);

    public static PowerSnapshot Read(DateTimeOffset now)
    {
        var status = SystemPower.Read();
        var batteries = BatteryDevice.ReadAll();
        double? cpu = PackageEnergyMeter.ReadWatts();
        return Combine(now, status, batteries, cpu);
    }

    /// <summary>True when Energy Saver (battery saver) is on: PowerScope sheds load, like Low Power Mode on the Mac.</summary>
    public static bool EnergySaverOn => SystemPower.Read() is { SystemStatusFlag: 1 };

    /// <summary>Closes the battery handles and the energy-meter query. They reopen on the next read.</summary>
    public static void ReleaseHardware()
    {
        BatteryDevice.Release();
        PackageEnergyMeter.Release();
    }

    internal static PowerSnapshot Combine(DateTimeOffset now, SystemPower.SYSTEM_POWER_STATUS? status,
        IReadOnlyList<BatteryDevice.Reading> batteries, double? cpuPackageW)
    {
        bool? external = status?.ACLineStatus switch
        {
            0 => false,
            1 => true,
            _ => null,
        };
        bool hasBattery = batteries.Count > 0 && status?.BatteryFlag != 128;
        if (!hasBattery)
        {
            return new PowerSnapshot
            {
                Date = now,
                HasBattery = false,
                ExternalConnected = external ?? true,
                CpuPackageW = cpuPackageW,
                IsLive = cpuPackageW is not null,
                TelemetryDate = now,
            };
        }

        long? remaining = SumOrNull(batteries.Select(b => b.RemainingMWh));
        long? full = SumOrNull(batteries.Select(b => b.FullMWh));
        long? design = SumOrNull(batteries.Select(b => b.DesignMWh));
        int? rateMW = batteries.All(b => b.RateMW is not null) ? batteries.Sum(b => b.RateMW!.Value) : null;
        var volts = batteries.Where(b => b.VoltageMV is not null).Select(b => b.VoltageMV!.Value / 1000.0).ToList();
        bool charging = batteries.Any(b => (b.PowerState & BatteryDevice.BATTERY_CHARGING) != 0);
        bool discharging = batteries.Any(b => (b.PowerState & BatteryDevice.BATTERY_DISCHARGING) != 0);

        double? percent = status is { BatteryLifePercent: <= 100 } s
            ? s.BatteryLifePercent
            : remaining is long r && full is long f && f > 0 ? Math.Min(100, 100.0 * r / f) : null;

        double? batteryW = rateMW / 1000.0;
        bool fullyCharged = external == true && !charging && (percent >= 100 || (remaining >= full && full > 0));
        bool inhibited = external == true && !charging && !discharging && !fullyCharged;

        int? toEmpty = null;
        if (external == false)
        {
            if (status is { BatteryLifeTime: > 0 } st)
            {
                toEmpty = st.BatteryLifeTime / 60;
            }
            else if (remaining is long rem && rateMW is int rate && rate < 0)
            {
                toEmpty = (int)Math.Round(rem / (double)-rate * 60);
            }
        }
        else if (external == true && discharging && remaining is long rem && rateMW is int rate && rate < 0)
        {
            // Draining on the adapter: Windows gives no estimate, so work it out from the rate.
            toEmpty = (int)Math.Round(rem / (double)-rate * 60);
        }

        int? toFull = null;
        if (external == true && charging && remaining is long remain && full is long cap && rateMW is int chargeRate && chargeRate > 0)
        {
            toFull = (int)Math.Round(Math.Max(0, cap - remain) / (double)chargeRate * 60);
        }

        return new PowerSnapshot
        {
            Date = now,
            HasBattery = true,
            ChargePercent = percent,
            IsCharging = charging,
            ExternalConnected = external,
            FullyCharged = fullyCharged,
            ChargeInhibited = inhibited,
            // On battery the battery is the only supply, so what it gives is what the PC uses.
            IncomingW = external == false ? 0 : null,
            SystemLoadW = external == false && batteryW is double w ? Math.Max(0, -w) : null,
            BatteryW = batteryW,
            CpuPackageW = cpuPackageW,
            MinutesToFull = toFull,
            MinutesToEmpty = toEmpty,
            CycleCount = batteries.Count == 1 ? batteries[0].CycleCount : null,
            FullChargeCapacity = (int?)full,
            DesignCapacity = (int?)design,
            RemainingCapacity = (int?)remaining,
            TemperatureC = batteries.Select(b => b.TemperatureC).FirstOrDefault(t => t is not null),
            BatteryVoltage = volts.Count > 0 ? volts.Average() : null,
            IsLive = batteryW is not null,
            TelemetryDate = now,
        };
    }

    private static long? SumOrNull(IEnumerable<long?> values)
    {
        long total = 0;
        foreach (long? v in values)
        {
            if (v is not long x)
            {
                return null;
            }
            total += x;
        }
        return total;
    }
}
