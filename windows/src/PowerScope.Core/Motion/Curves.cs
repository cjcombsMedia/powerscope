namespace PowerScope.Core.Motion;

/// <summary>
/// The timing curves the Mac app uses, reproduced exactly so every movement has the same feel:
/// SwiftUI's easeInOut / easeOut / easeIn (CSS-style cubic Béziers), SwiftUI springs given as duration
/// and bounce, and Core Animation's mass-stiffness-damping spring.
/// </summary>
public static class Curves
{
    public static readonly CubicBezier EaseInOut = new(0.42, 0, 0.58, 1);
    public static readonly CubicBezier EaseOut = new(0, 0, 0.58, 1);
    public static readonly CubicBezier EaseIn = new(0.42, 0, 1, 1);

    /// <summary>The genie's opening curve: flows out of the icon at once and settles.</summary>
    public static double CubicOut(double u) => 1 - Math.Pow(1 - u, 3);

    /// <summary>The genie's closing curve, like minimize.</summary>
    public static double CubicInOut(double u) => u < 0.5 ? 4 * u * u * u : 1 - Math.Pow(-2 * u + 2, 3) / 2;

    public static double Clamp01(double v) => Math.Clamp(v, 0, 1);
}

/// <summary>A CSS / Core Animation cubic Bézier timing function from (0,0) to (1,1).</summary>
public sealed class CubicBezier(double x1, double y1, double x2, double y2)
{
    public double Ease(double t)
    {
        t = Curves.Clamp01(t);
        if (t is 0 or 1)
        {
            return t;
        }
        // Solve x(s) = t for s with Newton steps, falling back to bisection.
        double s = t;
        for (int i = 0; i < 8; i++)
        {
            double x = Sample(s, x1, x2) - t;
            if (Math.Abs(x) < 1e-6)
            {
                return Sample(s, y1, y2);
            }
            double d = Derivative(s, x1, x2);
            if (Math.Abs(d) < 1e-6)
            {
                break;
            }
            s -= x / d;
        }
        double lo = 0, hi = 1;
        s = t;
        for (int i = 0; i < 30; i++)
        {
            double x = Sample(s, x1, x2);
            if (Math.Abs(x - t) < 1e-7)
            {
                break;
            }
            if (x < t)
            {
                lo = s;
            }
            else
            {
                hi = s;
            }
            s = (lo + hi) / 2;
        }
        return Sample(s, y1, y2);
    }

    private static double Sample(double s, double a, double b) =>
        ((1 - 3 * b + 3 * a) * s + (3 * b - 6 * a)) * s * s + 3 * a * s;

    private static double Derivative(double s, double a, double b) =>
        3 * (1 - 3 * b + 3 * a) * s * s + 2 * (3 * b - 6 * a) * s + 3 * a;
}

/// <summary>
/// A damped spring from 0 to 1 (mass 1). SwiftUI's <c>.spring(duration:bounce:)</c> maps to
/// stiffness (2π/duration)² and damping ratio 1 − bounce; Core Animation's springs give stiffness and
/// damping directly.
/// </summary>
public sealed class Spring
{
    private readonly double _omega;     // natural frequency
    private readonly double _zeta;      // damping ratio

    private Spring(double omega, double zeta)
    {
        _omega = omega;
        _zeta = zeta;
        SettlingDuration = zeta <= 0 ? 10 : Math.Log(1000) / (zeta * omega);
    }

    /// <summary>SwiftUI: <c>.spring(duration: d, bounce: b)</c>. <c>.smooth(duration:)</c> is bounce 0.</summary>
    public static Spring SwiftUI(double duration, double bounce) => new(2 * Math.PI / duration, 1 - bounce);

    /// <summary>Core Animation: CASpringAnimation(mass: 1, stiffness, damping).</summary>
    public static Spring CoreAnimation(double stiffness, double damping) =>
        new(Math.Sqrt(stiffness), damping / (2 * Math.Sqrt(stiffness)));

    /// <summary>Seconds until it's within 0.1% of rest.</summary>
    public double SettlingDuration { get; }

    /// <summary>Position at <paramref name="t"/> seconds, starting at 0 at rest and heading for 1.</summary>
    public double Value(double t)
    {
        if (t <= 0)
        {
            return 0;
        }
        double w = _omega, z = _zeta;
        if (z < 1)
        {
            double wd = w * Math.Sqrt(1 - z * z);
            return 1 - Math.Exp(-z * w * t) * (Math.Cos(wd * t) + z * w / wd * Math.Sin(wd * t));
        }
        if (z == 1)
        {
            return 1 - Math.Exp(-w * t) * (1 + w * t);
        }
        double r = w * Math.Sqrt(z * z - 1);
        double a = -z * w + r, b = -z * w - r;
        return 1 + (b * Math.Exp(a * t) - a * Math.Exp(b * t)) / (a - b);
    }

    public bool IsSettled(double t) => t >= SettlingDuration;
}
