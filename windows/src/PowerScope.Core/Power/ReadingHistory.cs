using PowerScope.Core.Model;

namespace PowerScope.Core.Power;

/// <summary>
/// Turns raw readings into what the card shows: watts eased toward each new reading (telemetry is noisy),
/// a plug or unplug shown at once, and the last five minutes kept for the sparkline. The Mac's
/// PowerMonitor.ingest, without the timers.
/// </summary>
public sealed class ReadingHistory
{
    public static readonly TimeSpan Window = TimeSpan.FromSeconds(300);
    /// <summary>Weight of a new reading in the displayed watts.</summary>
    public const double Smoothing = 0.5;

    private readonly List<PowerSample> _samples = [];
    private bool _freshStart = true;

    public PowerSnapshot Reading { get; private set; } = PowerSnapshot.Empty;
    public IReadOnlyList<PowerSample> Samples => _samples;
    public int SampleCount { get; private set; }

    /// <summary>Back from a pause of unknown length: forget the history and show the next reading as is.</summary>
    public void Reset()
    {
        _samples.Clear();
        _freshStart = true;
    }

    public PowerSnapshot Ingest(PowerSnapshot raw)
    {
        ArgumentNullException.ThrowIfNull(raw);
        SampleCount++;
        var shown = raw;
        var old = Reading;
        if (!_freshStart && old.Date != DateTimeOffset.MinValue && old.ExternalConnected == raw.ExternalConnected)
        {
            shown = raw with
            {
                IncomingW = Ease(old.IncomingW, raw.IncomingW),
                SystemLoadW = Ease(old.SystemLoadW, raw.SystemLoadW),
                BatteryW = Ease(old.BatteryW, raw.BatteryW),
                CpuPackageW = Ease(old.CpuPackageW, raw.CpuPackageW),
            };
        }
        _freshStart = false;
        Reading = shown;
        _samples.Add(new PowerSample(raw.Date, raw.IncomingW, raw.SystemLoadW ?? raw.CpuPackageW));
        if (_samples.Count > 0 && raw.Date - _samples[0].Date > Window)
        {
            _samples.RemoveAll(s => raw.Date - s.Date > Window);
        }
        return shown;
    }

    internal static double? Ease(double? old, double? next) =>
        next is not double n ? null : old is not double o ? n : o + (n - o) * Smoothing;

    /// <summary>For --debug-render: show a made-up reading and history.</summary>
    public void Replace(PowerSnapshot reading, IEnumerable<PowerSample> samples)
    {
        Reading = reading;
        _samples.Clear();
        _samples.AddRange(samples);
    }
}
