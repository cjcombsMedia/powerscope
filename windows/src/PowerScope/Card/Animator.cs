using PowerScope.Core.Motion;

namespace PowerScope.Card;

/// <summary>How a value moves to its new target: a timed curve or a spring.</summary>
internal sealed record Motion(double Duration, CubicBezier? Curve, Spring? Spring, double Delay = 0)
{
    /// <summary>SwiftUI <c>.easeInOut(duration:)</c>.</summary>
    public static Motion EaseInOut(double duration) => new(duration, Curves.EaseInOut, null);

    public static Motion EaseOut(double duration) => new(duration, Curves.EaseOut, null);

    /// <summary>SwiftUI <c>.spring(duration:bounce:)</c>.</summary>
    public static Motion SpringOf(double duration, double bounce)
    {
        var s = Core.Motion.Spring.SwiftUI(duration, bounce);
        return new(s.SettlingDuration, null, s);
    }

    /// <summary>The Mac app's <c>Animation.numberChange</c>: layout and text next to numbers.</summary>
    public static readonly Motion NumberChange = EaseInOut(0.3);

    /// <summary>The gauge ring: <c>.spring(duration: 0.9, bounce: 0.15)</c>.</summary>
    public static readonly Motion Ring = SpringOf(0.9, 0.15);

    public double Progress(double elapsed)
    {
        double t = elapsed - Delay;
        if (t <= 0)
        {
            return 0;
        }
        if (Spring is { } spring)
        {
            return spring.IsSettled(t) ? 1 : spring.Value(t);
        }
        return t >= Duration ? 1 : Curve!.Ease(t / Duration);
    }

    public bool Done(double elapsed) => elapsed - Delay >= Duration;
}

/// <summary>
/// SwiftUI-style implicit animation for an immediate-mode renderer. Each frame the card asks for the
/// value it wants ("this ring should be at 0.55"); when that target changes, the animator moves from
/// what's on screen now to the new target with the given motion, and reports that it's busy so the
/// card keeps drawing frames until everything has landed. Nothing ticks once all values are at rest.
/// </summary>
internal sealed class Animator
{
    private readonly Dictionary<string, Tween> _tweens = [];
    private readonly Dictionary<string, Fade> _fades = [];
    private readonly Dictionary<string, Trigger> _triggers = [];
    private readonly HashSet<string> _seen = [];

    /// <summary>Seconds, from the card's clock. Set before each frame.</summary>
    public double Now { get; set; }

    /// <summary>True while anything is still moving.</summary>
    public bool Busy { get; private set; }

    /// <summary>Debug renders and the genie snapshot show every value at rest.</summary>
    public bool Frozen { get; set; }

    /// <summary>Start of a frame: values not asked for this frame are dropped afterwards.</summary>
    public void BeginFrame()
    {
        Busy = false;
        _seen.Clear();
    }

    public void EndFrame()
    {
        foreach (string key in _tweens.Keys.Where(k => !_seen.Contains(k)).ToList())
        {
            _tweens.Remove(key);
        }
        foreach (string key in _fades.Keys.Where(k => !_seen.Contains(k)).ToList())
        {
            _fades.Remove(key);
        }
    }

    public void Reset()
    {
        _tweens.Clear();
        _fades.Clear();
        _triggers.Clear();
    }

    public void MarkBusy() => Busy = true;

    /// <summary>
    /// The value to draw for <paramref name="key"/>. A new key starts at <paramref name="from"/> (or at the
    /// target when null), so a fresh view can still animate in.
    /// </summary>
    public double Value(string key, double target, Motion motion, double? from = null)
    {
        _seen.Add(key);
        if (!_tweens.TryGetValue(key, out var tween))
        {
            tween = new Tween(from ?? target, target, Now, motion);
            _tweens[key] = tween;
        }
        else if (tween.Target != target)
        {
            double current = tween.At(Now);
            tween = new Tween(current, target, Now, motion);
            _tweens[key] = tween;
        }
        if (Frozen)
        {
            return target;
        }
        if (!tween.Motion.Done(Now - tween.Start))
        {
            Busy = true;
        }
        return tween.At(Now);
    }

    /// <summary>
    /// A crossfade between the old and new value of something that can't be interpolated (a sentence, a
    /// symbol). Returns what to draw with each one's opacity, newest last.
    /// </summary>
    public IReadOnlyList<(T Value, double Opacity)> CrossFade<T>(string key, T value, double duration) where T : notnull
    {
        _seen.Add(key);
        if (!_fades.TryGetValue(key, out var fade))
        {
            fade = new Fade(value, value, double.NegativeInfinity, duration);
            _fades[key] = fade;
        }
        else if (!Equals(fade.Current, value))
        {
            fade = new Fade(fade.Current, value, Now, duration);
            _fades[key] = fade;
        }
        double t = Frozen ? 1 : Curves.EaseInOut.Ease((Now - fade.Start) / fade.Duration);
        if (t >= 1 || Equals(fade.Previous, fade.Current))
        {
            return new[] { ((T)fade.Current, 1.0) };
        }
        Busy = true;
        return new[] { ((T)fade.Previous, 1 - t), ((T)fade.Current, t) };
    }

    /// <summary>
    /// Seconds since <paramref name="counter"/> last changed (SwiftUI's phaseAnimator trigger), or null
    /// if it never has while this key was on screen.
    /// </summary>
    public double? SinceTrigger(string key, int counter)
    {
        _seen.Add(key);
        if (!_triggers.TryGetValue(key, out var trigger))
        {
            _triggers[key] = new Trigger(counter, double.NegativeInfinity);
            return null;
        }
        if (trigger.Counter != counter)
        {
            trigger = new Trigger(counter, Now);
            _triggers[key] = trigger;
        }
        return double.IsNegativeInfinity(trigger.Start) ? null : Now - trigger.Start;
    }

    private sealed record Tween(double From, double Target, double Start, Motion Motion)
    {
        public double At(double now) => From + (Target - From) * Motion.Progress(now - Start);
    }

    private sealed record Fade(object Previous, object Current, double Start, double Duration);

    private sealed record Trigger(int Counter, double Start);
}
