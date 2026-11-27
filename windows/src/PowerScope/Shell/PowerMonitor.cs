using System.Globalization;
using Microsoft.UI.Dispatching;
using PowerScope.Core.Model;
using PowerScope.Core.Power;

namespace PowerScope.Shell;

/// <summary>
/// Keeps the current reading fresh: Windows' power notifications for plug, unplug and battery changes,
/// plus a poll for the live watts. PowerCoordinator decides how often (<see cref="Apply"/>): the interval
/// from Settings while the card is open, every 10 s for the tray icon alone, and nothing at all while
/// the screens are off or the PC is asleep. Reads run off the UI thread so the card never stutters.
/// </summary>
internal sealed class PowerMonitor
{
    private readonly AppSettings _settings;
    private readonly DispatcherQueue _queue;
    private readonly ReadingHistory _history = new();
    private readonly Lock _hardware = new();
    private DispatcherQueueTimer? _timer;
    private TimeSpan? _timerInterval;
    private readonly List<DispatcherQueueTimer> _followUps = [];
    private PowerPhase _phase = PowerPhase.Hidden;
    private bool _constrained;
    private bool _reading;
    private bool _readAgain;
    private bool _refreshQueued;

    public PowerMonitor(AppSettings settings, DispatcherQueue queue)
    {
        _settings = settings;
        _queue = queue;
        Energy = new EnergyMeter(queue, () => _history.Reading.CpuPackageW);
        _settings.Changed += () =>
        {
            if (Reschedule())
            {
                Log.Write($"monitor running: every {PollInterval.TotalSeconds:0} s (settings)");
            }
        };
    }

    public PowerSnapshot Reading => _history.Reading;
    public IReadOnlyList<PowerSample> History => _history.Samples;
    /// <summary>Goes up by one per reading, so the card can show each one arrive.</summary>
    public int SampleCount => _history.SampleCount;
    public EnergyMeter Energy { get; }

    /// <summary>A new reading landed (on the UI thread).</summary>
    public event Action? Changed;

    /// <summary>Called only by PowerCoordinator.</summary>
    public void Apply(PowerPhase phase, bool constrained)
    {
        var from = _phase;
        _phase = phase;
        _constrained = constrained;
        if (phase == PowerPhase.Card)
        {
            Energy.Start();
        }
        else
        {
            Energy.Stop();
        }

        if (phase < PowerPhase.Tray)
        {
            if (from >= PowerPhase.Tray)
            {
                StopAll();
                Log.Write(string.Create(CultureInfo.InvariantCulture,
                    $"monitor stopped: poll, follow-ups, battery handles, energy meter ({SampleCount} readings so far)"));
            }
            return;
        }
        string cleared = "";
        if (from <= PowerPhase.Hidden && SampleCount > 0)
        {
            // Back from a pause of unknown length: what was learned before may no longer hold.
            _history.Reset();
            cleared = "; history reset";
        }
        bool rescheduled = Reschedule();
        if (from <= PowerPhase.Hidden)
        {
            Refresh();
        }
        if (rescheduled || from <= PowerPhase.Hidden)
        {
            Log.Write(string.Create(CultureInfo.InvariantCulture,
                $"monitor running: every {PollInterval.TotalSeconds:0} s{cleared} ({SampleCount} readings so far)"));
        }
    }

    /// <summary>Reads now (coalesced: at most one read in flight, and one queued behind it).</summary>
    public void Refresh()
    {
        if (_phase < PowerPhase.Tray)
        {
            return;
        }
        if (_reading)
        {
            _readAgain = true;
            return;
        }
        _reading = true;
        Task.Run(() =>
        {
            lock (_hardware)
            {
                return PowerReader.Read();
            }
        }).ContinueWith(task =>
        {
            _queue.TryEnqueue(() =>
            {
                _reading = false;
                if (task.IsCompletedSuccessfully && _phase >= PowerPhase.Tray)
                {
                    _history.Ingest(task.Result);
                    Changed?.Invoke();
                }
                else if (task.Exception is { } ex)
                {
                    Log.Write($"read failed: {ex.GetBaseException().Message}");
                }
                if (_readAgain)
                {
                    _readAgain = false;
                    Refresh();
                }
            });
        }, TaskScheduler.Default);
    }

    /// <summary>
    /// A charger was plugged in or pulled out, or the battery changed state. One plug can send several
    /// notices, so they're coalesced into one read right away, with a few more while the watts settle.
    /// </summary>
    public void SomethingChanged(bool plugChange)
    {
        if (_refreshQueued || _phase < PowerPhase.Tray)
        {
            return;
        }
        _refreshQueued = true;
        _queue.TryEnqueue(DispatcherQueuePriority.Low, () =>
        {
            _refreshQueued = false;
            Refresh();
            // Card closed: Windows also sends these for every percent. Only a plug change needs follow-ups.
            if (_phase != PowerPhase.Card && !plugChange)
            {
                return;
            }
            foreach (var t in _followUps)
            {
                t.Stop();
            }
            _followUps.Clear();
            foreach (double delay in PhasePolicy.FollowUpDelays(_phase, _constrained))
            {
                var timer = _queue.CreateTimer();
                timer.Interval = TimeSpan.FromSeconds(delay);
                timer.IsRepeating = false;
                timer.Tick += (_, _) => Refresh();
                timer.Start();
                _followUps.Add(timer);
            }
        });
    }

    private TimeSpan PollInterval => PhasePolicy.PollInterval(_phase, _constrained, _settings.PollInterval) ?? TimeSpan.Zero;

    /// <summary>Returns true if the poll interval changed.</summary>
    private bool Reschedule()
    {
        if (_phase < PowerPhase.Tray)
        {
            return false;
        }
        var interval = PollInterval;
        if (interval == _timerInterval)
        {
            return false;
        }
        _timer?.Stop();
        _timer = _queue.CreateTimer();
        _timer.Interval = interval;
        _timer.IsRepeating = true;
        _timer.Tick += (_, _) => Refresh();
        _timer.Start();
        _timerInterval = interval;
        return true;
    }

    /// <summary>Nothing left running: no timers, no battery handles, no energy-meter query.</summary>
    private void StopAll()
    {
        _timer?.Stop();
        _timer = null;
        _timerInterval = null;
        foreach (var t in _followUps)
        {
            t.Stop();
        }
        _followUps.Clear();
        _refreshQueued = false;
        Task.Run(() =>
        {
            lock (_hardware)
            {
                PowerReader.ReleaseHardware();
            }
        });
    }

    /// <summary>For --debug-render and tests: show a made-up reading.</summary>
    public void Replace(PowerSnapshot reading, IEnumerable<PowerSample> samples)
    {
        _history.Replace(reading, samples);
        Changed?.Invoke();
    }
}
