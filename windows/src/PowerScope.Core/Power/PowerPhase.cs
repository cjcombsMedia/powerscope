namespace PowerScope.Core.Power;

/// <summary>How much PowerScope may do right now, from nothing to full speed. Same four phases as the Mac.</summary>
public enum PowerPhase
{
    /// <summary>The PC is going to sleep, or is asleep: no timers, no notifications, no battery handles.</summary>
    Asleep = 0,
    /// <summary>The screens are off, or the session is locked or switched out. Reads nothing, draws nothing.</summary>
    Hidden = 1,
    /// <summary>Card closed. The tray battery only needs the charge %, the state and the overlay.</summary>
    Tray = 2,
    /// <summary>Card open: reads at the interval chosen in Settings.</summary>
    Card = 3,
}

/// <summary>The rules that turn what's true about the PC into a phase and a pace. Pure, so it's tested.</summary>
public static class PhasePolicy
{
    /// <summary>Card closed: the tray icon is event-driven; this slow read only catches a charge state change.</summary>
    public static readonly TimeSpan TrayInterval = TimeSpan.FromSeconds(10);
    /// <summary>Hot or on Energy Saver: the slowest each phase will go.</summary>
    public static readonly TimeSpan ConstrainedTrayInterval = TimeSpan.FromSeconds(60);
    public static readonly TimeSpan ConstrainedCardInterval = TimeSpan.FromSeconds(5);

    public static PowerPhase Target(bool systemAsleep, bool screensOff, bool sessionActive, bool cardShown) =>
        systemAsleep ? PowerPhase.Asleep
        : screensOff || !sessionActive ? PowerPhase.Hidden
        : cardShown ? PowerPhase.Card
        : PowerPhase.Tray;

    public static TimeSpan? PollInterval(PowerPhase phase, bool constrained, double cardSeconds) => phase switch
    {
        PowerPhase.Card => constrained
            ? TimeSpan.FromSeconds(Math.Max(cardSeconds, ConstrainedCardInterval.TotalSeconds))
            : TimeSpan.FromSeconds(cardSeconds),
        PowerPhase.Tray => constrained ? ConstrainedTrayInterval : TrayInterval,
        _ => null,
    };

    /// <summary>
    /// Reads after a plug or unplug: dense at first while the card is open, so the watts settle on screen
    /// within a second or two. The tray only needs the state to settle.
    /// </summary>
    public static IReadOnlyList<double> FollowUpDelays(PowerPhase phase, bool constrained) => (phase, constrained) switch
    {
        (PowerPhase.Card, false) => [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0],
        (PowerPhase.Card, true) => [0.5, 1.5, 3.0],
        (PowerPhase.Tray, false) => [1.0, 3.0],
        (PowerPhase.Tray, true) => [2.0],
        _ => [],
    };
}
