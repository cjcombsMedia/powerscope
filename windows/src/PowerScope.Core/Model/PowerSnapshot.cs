namespace PowerScope.Core.Model;

/// <summary>
/// One reading of everything PowerScope shows. Every value is optional: null means this PC doesn't
/// report it, and the card says "Not available on this PC" instead of showing zero.
/// The Windows counterpart of the Mac app's PowerSnapshot, field for field where Windows has the data.
/// </summary>
public sealed record PowerSnapshot
{
    public DateTimeOffset Date { get; init; } = DateTimeOffset.MinValue;
    public bool HasBattery { get; init; }

    // Charge
    public double? ChargePercent { get; init; }
    public bool? IsCharging { get; init; }
    public bool? ExternalConnected { get; init; }
    public bool? FullyCharged { get; init; }
    /// <summary>Plugged in, below full, and not charging: a charge limit or battery care is holding it.</summary>
    public bool? ChargeInhibited { get; init; }

    // Power flow, in watts
    /// <summary>Adapter to PC.</summary>
    public double? IncomingW { get; init; }
    /// <summary>What the PC itself is using.</summary>
    public double? SystemLoadW { get; init; }
    /// <summary>+ into the battery, − out of it.</summary>
    public double? BatteryW { get; init; }
    /// <summary>The processor package alone, from its energy meter (RAPL). Not the whole PC.</summary>
    public double? CpuPackageW { get; init; }
    public IReadOnlyList<AccessoryOutput> AccessoryOutputs { get; init; } = [];

    public AdapterInfo? Adapter { get; init; }
    public PowerPort? Port { get; init; }

    // Time, in minutes
    public int? MinutesToFull { get; init; }
    public int? MinutesToEmpty { get; init; }

    // Health. Windows reports capacities in mWh, not the Mac's mAh.
    public int? CycleCount { get; init; }
    public int? DesignCycleCount { get; init; }
    public int? FullChargeCapacity { get; init; }
    public int? DesignCapacity { get; init; }
    public int? RemainingCapacity { get; init; }
    public double? TemperatureC { get; init; }
    /// <summary>Volts.</summary>
    public double? BatteryVoltage { get; init; }

    /// <summary>True when the watts come straight from the battery and energy meters at read time.</summary>
    public bool IsLive { get; init; }
    /// <summary>When the battery data last changed, for the "Updated … ago" pill when it isn't live.</summary>
    public DateTimeOffset? TelemetryDate { get; init; }

    public static PowerSnapshot Empty { get; } = new();

    /// <summary>Battery flow under this many watts counts as idle, so the state doesn't flicker.</summary>
    public const double IdleWatts = 0.5;

    public PowerState State
    {
        get
        {
            if (!HasBattery)
            {
                return ExternalConnected == true ? PowerState.Full : PowerState.NoBattery;
            }
            if (ExternalConnected is not bool external)
            {
                return PowerState.Unknown;
            }
            if (!external)
            {
                return PowerState.OnBattery;
            }
            if (BatteryW is double w)
            {
                if (w > IdleWatts)
                {
                    return PowerState.Charging;
                }
                if (w < -IdleWatts)
                {
                    return PowerState.DrainingOnAdapter;
                }
            }
            if (IsCharging == true && ChargeInhibited != true && FullyCharged != true)
            {
                return PowerState.Charging;
            }
            if (FullyCharged == true || (ChargePercent ?? 0) >= 100)
            {
                return PowerState.Full;
            }
            return PowerState.Holding;
        }
    }

    public double? HealthPercent =>
        FullChargeCapacity is int full && DesignCapacity is int design && design > 0 && full > 0
            ? (double)full / design * 100
            : null;

    public double? TemperatureF => TemperatureC * 9 / 5 + 32;

    public double AccessoryW => AccessoryOutputs.Sum(o => o.Watts);
}

public enum PowerState
{
    Charging,
    /// <summary>Plugged in, not charging (a charge limit or battery care).</summary>
    Holding,
    Full,
    /// <summary>Plugged in, but the PC uses more than the adapter supplies.</summary>
    DrainingOnAdapter,
    OnBattery,
    NoBattery,
    Unknown,
}

public sealed record AdapterInfo(string? Name, double? RatedW, double? Voltage, double? Current, bool? IsWireless);

public enum PortKind
{
    MagSafe,
    UsbC,
    Other,
}

/// <summary>The physical port the power is coming in on, when Windows says.</summary>
public sealed record PowerPort
{
    public PortKind Kind { get; init; }
    public string TypeName { get; init; } = "";
    public int? Number { get; init; }
    public int? ControllerIndex { get; init; }
    public string? SourceName { get; init; }
    public double? NegotiatedVoltage { get; init; }
    public double? NegotiatedCurrent { get; init; }
    public double? NegotiatedW { get; init; }
    public bool IsOnlyPortOfKind { get; init; }
}

/// <summary>Power the PC is sending out to a USB-C device.</summary>
public sealed record AccessoryOutput
{
    public int? PortIndex { get; init; }
    public double Watts { get; init; }
    public double? Voltage { get; init; }
    public double? Current { get; init; }
    public int? PortNumber { get; init; }
    public string? DeviceName { get; init; }
    public DateTimeOffset? ConnectedSince { get; init; }
    public int Id => PortIndex ?? -1;
}

public readonly record struct PowerSample(DateTimeOffset Date, double? IncomingW, double? SystemLoadW);
