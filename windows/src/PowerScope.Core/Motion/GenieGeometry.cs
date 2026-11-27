namespace PowerScope.Core.Motion;

/// <summary>A rectangle in device-independent pixels, y down.</summary>
public readonly record struct RectD(double X, double Y, double Width, double Height)
{
    public double Left => X;
    public double Top => Y;
    public double Right => X + Width;
    public double Bottom => Y + Height;
    public double CenterX => X + Width / 2;
    public double CenterY => Y + Height / 2;
}

/// <summary>
/// The minimize-to-Dock "genie" shape, the Mac app's GenieGeometry line for line. Coordinates are top
/// down (y grows downward); progress 0 = fully open, 1 = fully inside the icon.
///
/// On the Mac the icon is always above the card (the menu bar). On Windows the tray icon is usually
/// below it (the taskbar), so the geometry can work mirrored: <see cref="TargetBelow"/> flips the
/// vertical axis, runs the same math, and flips the answer back.
/// </summary>
public sealed class GenieGeometry
{
    private readonly RectD _panel;
    private readonly double _contentFar;
    private readonly double _targetX;
    private readonly double _targetY;
    private readonly double _targetWidth;
    private readonly double _height;

    /// <param name="panel">The card window, in overlay coordinates.</param>
    /// <param name="contentFar">The edge of the visible card farthest from the icon (its shadow margin excluded).</param>
    /// <param name="targetX">The icon's center.</param>
    /// <param name="targetY">The icon edge the card pours from.</param>
    /// <param name="targetWidth">How narrow the funnel gets at the icon.</param>
    /// <param name="height">Overlay height.</param>
    /// <param name="targetBelow">True when the icon is below the card (a taskbar at the bottom).</param>
    public GenieGeometry(RectD panel, double contentFar, double targetX, double targetY, double targetWidth, double height, bool targetBelow)
    {
        TargetBelow = targetBelow;
        _height = height;
        _targetWidth = targetWidth;
        _targetX = targetX;
        if (targetBelow)
        {
            _panel = new RectD(panel.X, height - panel.Bottom, panel.Width, panel.Height);
            _contentFar = height - contentFar;
            _targetY = height - targetY;
        }
        else
        {
            _panel = panel;
            _contentFar = contentFar;
            _targetY = targetY;
        }
    }

    public bool TargetBelow { get; }

    /// <summary>Where the horizontal slice originally spanning <paramref name="top"/>…<paramref name="bottom"/> sits at <paramref name="p"/>.</summary>
    public RectD Frame(double top, double bottom, double p)
    {
        if (TargetBelow)
        {
            var f = FrameUp(_height - bottom, _height - top, p);
            return new RectD(f.X, _height - f.Bottom, f.Width, f.Height);
        }
        return FrameUp(top, bottom, p);
    }

    private RectD FrameUp(double top, double bottom, double p)
    {
        // Phase 1: the sides bend into a funnel toward the icon. Phase 2 (overlapping): content slides up through it.
        double bend = Ease(Curves.Clamp01(p / 0.45));
        double slide = Curves.Clamp01((p - 0.18) / 0.82);   // already eased in time; easing again would stall the tail
        double travel = Math.Max(1, _contentFar - _targetY);
        double t = Math.Max(_targetY, top - slide * travel);
        double b = Math.Max(_targetY, bottom - slide * travel);
        double f = Curves.Clamp01(((t + b) / 2 - _targetY) / travel);   // 0 at the icon, 1 at the panel's far edge
        double funnel = f * f * (3 - 2 * f);
        double spread = 1 + (funnel - 1) * bend;
        double left = Mix(_targetX - _targetWidth / 2, _panel.Left, spread);
        double right = Mix(_targetX + _targetWidth / 2, _panel.Right, spread);
        return new RectD(left, t, Math.Max(0, right - left), b - t);
    }

    public static double Opacity(double p)
    {
        double fade = Curves.Clamp01((p - 0.72) / 0.28);
        return 1 - 0.85 * fade * fade * (3 - 2 * fade);
    }

    private static double Mix(double a, double b, double t) => a + (b - a) * t;

    private static double Ease(double t) => t < 0.5 ? 4 * t * t * t : 1 - Math.Pow(-2 * t + 2, 3) / 2;
}
