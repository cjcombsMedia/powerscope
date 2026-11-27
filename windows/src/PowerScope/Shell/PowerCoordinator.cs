using Microsoft.UI.Dispatching;
using PowerScope.Core.Power;

namespace PowerScope.Shell;

/// <summary>
/// The one place PowerScope pauses and resumes, the Mac's PowerCoordinator on Windows' signals. It listens
/// for sleep, wake, the screens going off, the session locking or switching, and Energy Saver; works out
/// the phase; and tells each part what to do. While the card is closed the process runs in Windows'
/// EcoQoS mode ("Efficiency mode" in Task Manager), the counterpart of App Nap.
/// </summary>
internal sealed unsafe class PowerCoordinator
{
    private readonly PowerMonitor _monitor;
    private readonly DispatcherQueue _queue;
    private readonly Action<bool> _setTrayPaused;
    private readonly Action<string> _closeCardNow;

    private bool _systemAsleep;
    private bool _screensOff;
    private bool _sessionActive = true;
    private bool _cardShown;
    private bool _constrained;

    private PowerPhase _phase = PowerPhase.Hidden;
    private bool _appliedConstrained;
    private bool _applied;
    private bool _started;
    private DateTime? _sleptAt;
    private DispatcherQueueTimer? _pendingWake;
    private bool? _ecoApplied;

    public PowerCoordinator(PowerMonitor monitor, DispatcherQueue queue, Action<bool> setTrayPaused, Action<string> closeCardNow)
    {
        _monitor = monitor;
        _queue = queue;
        _setTrayPaused = setTrayPaused;
        _closeCardNow = closeCardNow;
    }

    public PowerPhase Phase => _phase;

    public void Start()
    {
        _constrained = PowerReader.EnergySaverOn;
        _started = true;
        Update("launch");
    }

    /// <summary>The card opened or closed.</summary>
    public void CardVisibilityChanged(bool shown, string reason)
    {
        _cardShown = shown;
        Update(reason);
    }

    /// <summary>The person clicked the tray icon, so the PC is awake and on screen whatever we last heard.</summary>
    public void UserIsHere()
    {
        if (_phase > PowerPhase.Hidden)
        {
            return;
        }
        Log.Write($"User clicked while {_phase}; resuming now");
        CancelWake();
        _systemAsleep = false;
        _screensOff = false;
        _sessionActive = true;
        Update("user clicked the tray icon");
    }

    public void Handle(SystemEvent e)
    {
        switch (e)
        {
            case SystemEvent.WillSleep:
                // Must return quickly; Windows gives apps about two seconds here.
                CancelWake();
                _systemAsleep = true;
                _sleptAt = DateTime.Now;
                Update("system will sleep");
                break;
            case SystemEvent.DidWake:
                if (!_systemAsleep)
                {
                    break;   // both resume notices arrive; act on the first
                }
                var slept = _sleptAt is DateTime at ? DateTime.Now - at : (TimeSpan?)null;
                _sleptAt = null;
                ScheduleWake(slept is TimeSpan s ? $"after {Duration(s)} asleep" : "with no will-sleep seen");
                break;
            case SystemEvent.ScreensOff:
                _screensOff = true;
                Update("screens off");
                break;
            case SystemEvent.ScreensOn:
                if (!_screensOff)
                {
                    break;
                }
                _screensOff = false;
                if (_systemAsleep && _pendingWake is null)
                {
                    ScheduleWake("(screens came on first)");
                    break;
                }
                Update("screens on");
                break;
            case SystemEvent.SessionInactive:
                _sessionActive = false;
                Update("session locked or switched out");
                break;
            case SystemEvent.SessionActive:
                _sessionActive = true;
                Update("session active");
                break;
            case SystemEvent.LoadChanged:
                _constrained = PowerReader.EnergySaverOn;
                Update($"Energy Saver {(_constrained ? "on" : "off")}");
                break;
            case SystemEvent.PowerSourceChanged:
                _monitor.SomethingChanged(plugChange: true);
                break;
            case SystemEvent.BatteryChanged:
                _monitor.SomethingChanged(plugChange: false);
                break;
        }
    }

    /// <summary>Resume after a random 1–5 s, so PowerScope isn't one of the many apps all waking at once.</summary>
    private void ScheduleWake(string note)
    {
        CancelWake();
        double delay = 1 + Random.Shared.NextDouble() * 4;
        Log.Write($"System woke {note}; resuming in {delay:0.0} s");
        var timer = _queue.CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(delay);
        timer.IsRepeating = false;
        timer.Tick += (_, _) =>
        {
            _pendingWake = null;
            _systemAsleep = false;
            Update("system woke");
        };
        _pendingWake = timer;
        timer.Start();
    }

    private void CancelWake()
    {
        _pendingWake?.Stop();
        _pendingWake = null;
    }

    private void Update(string reason)
    {
        if (!_started)
        {
            return;
        }
        var target = PhasePolicy.Target(_systemAsleep, _screensOff, _sessionActive, _cardShown);
        if (_applied && target == _phase && _constrained == _appliedConstrained)
        {
            return;
        }
        string from = _applied ? _phase.ToString() : "not running";
        string verb = !_applied ? "start" : target < _phase ? "pause" : target > _phase ? "resume" : "adjust";
        _phase = target;
        _appliedConstrained = _constrained;
        _applied = true;
        Log.Write($"{verb}: {from} -> {target} ({reason}){(_constrained ? ", shedding load" : "")}");

        if (target <= PowerPhase.Hidden)
        {
            _cardShown = false;
            _closeCardNow(reason);      // stops the card's frame loop at once
            _setTrayPaused(true);
        }
        else
        {
            _setTrayPaused(false);
        }
        _monitor.Apply(target, _constrained);
        ApplyEfficiencyMode(target != PowerPhase.Card);
    }

    private void ApplyEfficiencyMode(bool eco)
    {
        if (_ecoApplied == eco)
        {
            return;
        }
        var state = new Native.PROCESS_POWER_THROTTLING_STATE
        {
            Version = Native.PROCESS_POWER_THROTTLING_CURRENT_VERSION,
            ControlMask = Native.PROCESS_POWER_THROTTLING_EXECUTION_SPEED,
            StateMask = eco ? Native.PROCESS_POWER_THROTTLING_EXECUTION_SPEED : 0,
        };
        if (Native.SetProcessInformation(Native.GetCurrentProcess(), Native.ProcessPowerThrottling, &state,
                (uint)sizeof(Native.PROCESS_POWER_THROTTLING_STATE)))
        {
            _ecoApplied = eco;
        }
        if (eco)
        {
            // Card closed: hand the card's memory back to Windows until it opens again.
            Native.EmptyWorkingSet(Native.GetCurrentProcess());
        }
    }

    private static string Duration(TimeSpan t)
    {
        int s = (int)Math.Round(t.TotalSeconds);
        if (s < 120)
        {
            return $"{s} s";
        }
        return s < 7200 ? $"{s / 60} min" : $"{s / 3600} h {s % 3600 / 60} min";
    }
}
