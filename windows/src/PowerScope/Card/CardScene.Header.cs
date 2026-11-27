using System.Globalization;
using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Brushes;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Geometry;
using PowerScope.Core.Model;
using Windows.Foundation;
using Windows.UI;

namespace PowerScope.Card;

internal sealed partial class CardScene
{
    public const string BrandName = "CJ's PowerScope";

    // MARK: Header

    private float Header(float x, float y, bool interactive)
    {
        var title = new TextStyle(13, Weight.Semibold);
        var source = new TextStyle(11);
        float textH = Text.LineHeight(title) + Text.LineHeight(source);
        float h = Math.Max(Math.Max(24, textH), 26);

        if (_ds is { } brandDs)
        {
            float by = y + (h - 24) / 2;
            Cached(brandDs, "brand", Theme.IsDark.ToString(), new Rect(x - 1, by - 1, 26, 26),
                s => BrandMark.Draw(s, x, by, 24, Theme.IsDark, Theme));
        }
        float tx = x + 24 + 9, ty = y + (h - textH) / 2;
        _text.Draw(_ds, BrandName, title, tx, ty, Theme.Primary);
        _text.Draw(_ds, SourceLine, source, tx, ty + Text.LineHeight(title), Theme.Secondary);

        // Gear, then the LIVE pill to its left.
        float gearX = x + ContentWidth - 26, gearY = y + (h - 26) / 2;
        if (_ds is { } ds)
        {
            ds.FillCircle(gearX + 13, gearY + 13, 13, Theme.Ink_(0.06));
        }
        Symbol(Icon.Gear, gearX + 13, gearY + 13, 13, Theme.Secondary);
        if (interactive)
        {
            Hits.Add(new Hit(new Rect(gearX, gearY, 26, 26), "gear", "Settings"));
        }
        float pillW = LivePillWidth();
        LivePill(gearX - 9 - pillW, y + (h - 18) / 2, pillW);
        return h;
    }

    private string SourceLine => R.ExternalConnected switch
    {
        true => R.HasBattery ? "On power adapter" : "On power",
        false => "On battery",
        null => "Power source unknown",
    };

    private bool LiveShown => R.IsLive;

    private string StaleText
    {
        get
        {
            if (R.TelemetryDate is not DateTimeOffset date)
            {
                return "Not live";
            }
            int age = Math.Max(0, (int)(_in.Now - date).TotalSeconds);
            return age < 60
                ? string.Create(CultureInfo.InvariantCulture, $"Updated {age} s ago")
                : string.Create(CultureInfo.InvariantCulture, $"Updated {age / 60} min ago");
        }
    }

    private float LivePillWidth()
    {
        float label = LiveShown
            ? _text.Width("LIVE", new TextStyle(9.5f, Weight.Bold, 0.6f))
            : _text.Width(StaleText, new TextStyle(10, Weight.Medium, Tabular: true));
        return 5 + 12 + 5 + label + 8;
    }

    /// <summary>"LIVE" with a ring that pulses each time a reading arrives; otherwise how old the data is.</summary>
    private void LivePill(float x, float y, float w)
    {
        var tint = LiveShown ? Theme.Charge : Theme.Secondary;
        Capsule(new Rect(x, y, w, 18), Theme.WithAlpha(tint, LiveShown ? 0.13 : 0.13 / 0.55 * 0.55));
        float cx = x + 5 + 6, cy = y + 9;
        if (LiveShown)
        {
            // phaseAnimator: rest → start (scale 0.5, opacity 0.9) → expand (scale 1.7, opacity 0) over 0.9 s.
            if (Anim.SinceTrigger("live-pulse", _in.SampleCount) is double since && since < 0.9 && !Anim.Frozen)
            {
                double start = Anim.Now - since;
                var charge = Theme.Charge;
                Moving(ds =>
                {
                    double t = Anim.Now - start;
                    if (t >= 0.9)
                    {
                        return false;
                    }
                    double e = Core.Motion.Curves.EaseOut.Ease(t / 0.9);
                    float scale = (float)(0.5 + (1.7 - 0.5) * e);
                    ds.DrawCircle(cx, cy, 6 * scale - 0.75f * scale, Theme.WithAlpha(charge, 0.9 * (1 - e)), 1.5f * scale);
                    ds.FillCircle(cx, cy, 3, charge);
                    return true;
                });
            }
            _ds?.FillCircle(cx, cy, 3, Theme.Charge);
            _text.Draw(_ds, "LIVE", new TextStyle(9.5f, Weight.Bold, 0.6f), x + 22, y + (18 - Text.LineHeight(new TextStyle(9.5f))) / 2, Theme.Charge);
            Tooltip(new Rect(x, y, w, 18),
                string.Create(CultureInfo.InvariantCulture,
                    $"Watts update every {(int)_in.PollInterval} s from the battery and the processor's energy meter. Capacity and health come from the battery driver."));
        }
        else
        {
            _ds?.FillCircle(cx, cy, 3, Theme.Secondary);
            var style = new TextStyle(10, Weight.Medium, Tabular: true);
            _text.Draw(_ds, StaleText, style, x + 22, y + (18 - Text.LineHeight(style)) / 2, Theme.Secondary);
            Tooltip(new Rect(x, y, w, 18), "This PC's battery doesn't report live watts. Readings refresh when Windows updates the battery.");
            NeedsClock = true;   // the age counts up once a second
        }
    }

    // MARK: Hero

    private float Hero(float x, float y)
    {
        var titleStyle = new TextStyle(19, Weight.Semibold);
        var detailStyle = new TextStyle(12, Tabular: true);
        float textX = x + 118 + 16;
        float textW = ContentWidth - 118 - 16;
        string detail = Detail;
        float titleH = Text.LineHeight(titleStyle);
        float detailH = _text.Height(detail, detailStyle, textW);
        float pillH = 2 + StatePillHeight;
        float stackH = titleH + 5 + detailH + 5 + pillH;
        float h = Math.Max(118, stackH);

        Gauge(x, y + (h - 118) / 2);

        // The detail's height eases with numberChange when it gains or loses a line.
        float shownDetailH = (float)Anim.Value("hero-detail-h", detailH, Motion.NumberChange);
        float shownStack = titleH + 5 + shownDetailH + 5 + pillH;
        float ty = y + (h - shownStack) / 2;
        var fitted = _text.Fit(Title, titleStyle, textW, 0.75f);
        foreach (var (value, opacity) in Anim.CrossFade("hero-title", Title, 0.3))
        {
            _text.Draw(_ds, value, _text.Fit(value, titleStyle, textW, 0.75f), textX, ty + (titleH - Text.LineHeight(fitted)) / 2,
                Theme.WithAlpha(Theme.Primary, opacity));
        }
        FadedText("hero-detail", detail, detailStyle, textX, ty + titleH + 5, Theme.Secondary, textW);
        StatePill(textX, ty + titleH + 5 + shownDetailH + 5 + 2);
        return h;
    }

    private string Title => R.State switch
    {
        PowerState.Charging => "Charging",
        PowerState.Holding => "Not Charging",
        PowerState.Full => "Fully Charged",
        PowerState.DrainingOnAdapter => "Draining on Adapter",
        PowerState.OnBattery => "On Battery",
        PowerState.NoBattery => "No Battery",
        _ => "Reading…",
    };

    private string Detail
    {
        get
        {
            switch (R.State)
            {
                case PowerState.Charging:
                    return R.MinutesToFull is int m ? $"Full in about {Format.DurationPhrase(m)}." : "Working out the time to full.";
                case PowerState.Holding:
                    return R.ChargeInhibited == true
                        ? "Charging is on hold (a charge limit or battery care). The adapter runs the PC."
                        : "Plugged in. The adapter runs the PC.";
                case PowerState.Full:
                    return "The adapter runs the PC.";
                case PowerState.DrainingOnAdapter:
                    if (R.SystemLoadW is double use && R.IncomingW is double get)
                    {
                        return $"The PC uses {Format.Watts(use)} W but the adapter gives {Format.Watts(get)} W. The battery covers the rest.";
                    }
                    return "The adapter can't keep up, so the battery covers the rest.";
                case PowerState.OnBattery:
                    return R.MinutesToEmpty is int left ? $"About {Format.DurationPhrase(left)} left at this rate." : "Working out the time remaining.";
                case PowerState.NoBattery:
                    return "This PC runs from its adapter.";
                default:
                    return "Waiting for the first reading.";
            }
        }
    }

    // MARK: State pill

    private static float StatePillHeight => Math.Max(9, Text.LineHeight(new TextStyle(10))) + 6;

    private void StatePill(float x, float y)
    {
        var state = R.State;
        var (label, icon, tint) = state switch
        {
            PowerState.Charging => ("Power in", Icon.ArrowDownCircle, Theme.Charge),
            PowerState.Holding or PowerState.Full => ("On adapter", Icon.Plug, Theme.Inflow),
            PowerState.NoBattery => ("Adapter only", Icon.Plug, Theme.Inflow),
            PowerState.DrainingOnAdapter => ("Battery assisting", Icon.Warning, Theme.Discharge),
            PowerState.OnBattery => ("Power out", Icon.ArrowUpCircle, Theme.Discharge),
            _ => ("Waiting", Icon.EllipsisCircle, Theme.Secondary),
        };
        var style = new TextStyle(10, Weight.Semibold);
        float iconW = Icons.Width(icon, 9);
        float w = 8 + iconW + 4 + _text.Width(label, style) + 8;
        float h = StatePillHeight;
        Capsule(new Rect(x, y, w, h), Theme.WithAlpha(tint, 0.14));
        Symbol(icon, x + 8 + iconW / 2, y + h / 2, 9, tint);
        _text.Draw(_ds, label, style, x + 8 + iconW + 4, y + (h - Text.LineHeight(style)) / 2, tint);
    }

    // MARK: Gauge

    private const float Line = 12;

    /// <summary>The big ring: fill and color follow the charge thresholds; a spark runs along it while charging.</summary>
    private void Gauge(float x, float y)
    {
        double? percent = R.HasBattery ? R.ChargePercent : null;
        var state = R.State;
        var color = LevelColor;
        double target = _in.Revealed ? Math.Clamp((percent ?? 0) / 100, 0, 1) : 0;
        // The spring is for the ring only; on the digits it made them overshoot.
        double fraction = Anim.Value("gauge", target, Motion.Ring, from: 0);
        var center = new Vector2(x + 59, y + 59);
        const float radius = 53;

        if (_ds is { } session)
        {
            // The ring (track, glow and gradient arc) is drawn once per fill and color, then copied.
            string key = string.Create(System.Globalization.CultureInfo.InvariantCulture, $"{fraction:0.0000}|{color}|{Theme.IsDark}");
            var bounds = new Rect(x - 20, y - 20, 158, 158);
            Cached(session, "ring", key, bounds, ds =>
            {
                ds.DrawCircle(center, radius, Theme.Ink_(0.08), Line);
                if (fraction > 0.004)
                {
                    var arc = Arc(ds, center, radius, fraction);
                    var round = new CanvasStrokeStyle { StartCap = CanvasCapStyle.Round, EndCap = CanvasCapStyle.Round };
                    // Glow: the arc at half strength, blurred 7.
                    using (var list = new CanvasCommandList(ds))
                    {
                        using (var s = list.CreateDrawingSession())
                        {
                            s.DrawGeometry(arc, Theme.WithAlpha(color, 0.5), Line, round);
                        }
                        using var blur = new GaussianBlurEffect { Source = list, BlurAmount = 3.5f, BorderMode = EffectBorderMode.Soft };
                        ds.DrawImage(blur);
                    }
                    ConicArc(ds, arc.Stroke(Line, round), center, color, fraction);
                }
            });
        }
        if (state == PowerState.Charging && _in.Revealed && !_in.Snapshot && fraction > 0.03 && !Anim.Frozen)
        {
            Moving(ds =>
            {
                ChargingSpark(ds, center, radius, fraction);
                return true;
            });
        }

        // Digits, % and the state symbol, centered.
        var digits = new TextStyle(34, Weight.Bold, Tabular: true);
        var pct = new TextStyle(15, Weight.Semibold);
        string number = percent is double p ? ((int)Math.Round(p, MidpointRounding.AwayFromZero)).ToString(CultureInfo.InvariantCulture) : "—";
        float numW = RollingText.Measure(_text, number, digits);
        float pctW = percent is null ? 0 : 1 + _text.Width("%", pct);
        float symbolH = 13;
        float blockH = Text.LineHeight(digits) + symbolH;
        float top = center.Y - blockH / 2;
        float left = center.X - (numW + pctW) / 2;
        bool down = state is PowerState.OnBattery or PowerState.DrainingOnAdapter;
        Rolling.Draw(_ds, Anim, _text, "gauge-digits", number, digits, left, top, Theme.Primary, 15, down);
        if (percent is not null)
        {
            // First-text-baseline alignment with the big digits.
            float baseline = top + Text.Baseline(digits);
            _text.Draw(_ds, "%", pct, left + numW + 1, baseline - Text.Baseline(pct), Theme.Secondary);
        }
        var (icon, tint) = state switch
        {
            PowerState.Charging => (Icon.Bolt, Theme.Charge),
            PowerState.Holding or PowerState.Full or PowerState.DrainingOnAdapter or PowerState.NoBattery => (Icon.Plug, Theme.Secondary),
            PowerState.OnBattery => (Icon.Battery75, Theme.Discharge),
            _ => (Icon.Ellipsis, Theme.Secondary),
        };
        if (state == PowerState.DrainingOnAdapter)
        {
            tint = Theme.Discharge;
        }
        // contentTransition(.symbolEffect(.replace)): the old symbol shrinks and fades as the new one grows in.
        foreach (var ((i, c), opacity) in Anim.CrossFade("gauge-symbol", (icon, tint), 0.3))
        {
            float scale = (float)(0.6 + 0.4 * opacity);
            Symbol(i, center.X, top + Text.LineHeight(digits) + symbolH / 2, 11 * scale, Theme.WithAlpha(c, opacity));
        }
    }

    private static CanvasGeometry Arc(ICanvasResourceCreator device, Vector2 center, float radius, double fraction)
    {
        using var pb = new CanvasPathBuilder(device);
        float start = -MathF.PI / 2;
        float sweep = (float)(2 * Math.PI * Math.Min(fraction, 0.9999));
        pb.BeginFigure(center + new Vector2(MathF.Cos(start), MathF.Sin(start)) * radius);
        pb.AddArc(center, radius, radius, start, sweep);
        pb.EndFigure(CanvasFigureLoop.Open);
        return CanvasGeometry.CreatePath(pb);
    }

    /// <summary>
    /// The arc's AngularGradient (the charge color at 60% at 12 o'clock, full at the end of the fill),
    /// painted as thin wedges clipped to the stroked arc.
    /// </summary>
    private static void ConicArc(CanvasDrawingSession ds, CanvasGeometry stroke, Vector2 center, Color color, double fraction)
    {
        double span = 2 * Math.PI * Math.Max(fraction, 0.02);
        var start = Theme.WithAlpha(color, 0.6);
        // Edge-to-edge wedges, drawn without antialiasing so neighbors neither overlap nor leave seams;
        // the clip to the stroked arc supplies the smooth edges.
        using var layer = ds.CreateLayer(1, stroke);
        var aa = ds.Antialiasing;
        ds.Antialiasing = CanvasAntialiasing.Aliased;
        const int steps = 180;
        double from = -Math.PI / 2 - 0.25, to = -Math.PI / 2 + 2 * Math.PI * fraction + 0.25;
        double step = (to - from) / steps;
        float r = 80;
        for (int i = 0; i < steps; i++)
        {
            double a0 = from + i * step, a1 = a0 + step;
            double t = Math.Clamp((a0 + step / 2 + Math.PI / 2) / span, 0, 1);
            using var wedge = CanvasGeometry.CreatePolygon(ds,
            [
                center,
                center + new Vector2((float)Math.Cos(a0), (float)Math.Sin(a0)) * r,
                center + new Vector2((float)Math.Cos(a1), (float)Math.Sin(a1)) * r,
            ]);
            ds.FillGeometry(wedge, Theme.Mix(start, color, t));
        }
        ds.Antialiasing = aa;
    }

    /// <summary>A bright point that sweeps from the top of the ring to the end of the fill, every 2.2 s.</summary>
    private void ChargingSpark(CanvasDrawingSession ds, Vector2 center, float radius, double fraction)
    {
        if (fraction <= 0.03 || Anim.Frozen)
        {
            return;
        }
        const double period = 2.2;
        double u = Anim.Now % period / period;
        double angle = (-90 + 360 * fraction * u) * Math.PI / 180;
        var p = center + new Vector2((float)Math.Cos(angle), (float)Math.Sin(angle)) * radius;
        double fade = Math.Sin(u * Math.PI);
        using (var list = new CanvasCommandList(ds))
        {
            using (var s = list.CreateDrawingSession())
            {
                s.FillCircle(p, Line, Theme.Grey(1, 0.45 * fade));
            }
            using var blur = new GaussianBlurEffect { Source = list, BlurAmount = 2, BorderMode = EffectBorderMode.Soft };
            ds.DrawImage(blur);
        }
        ds.FillCircle(p, Line * 0.3f, Theme.Grey(1, 0.95 * fade));
    }
}

/// <summary>The app icon, small: the same black tile, white charge ring and yellow bolt as the real icon.</summary>
internal static class BrandMark
{
    // From tools/make-icon.py (BrandMarkGeometry.swift on the Mac).
    private const float Stroke = 0.03320f;
    private const float RingRadius = 0.29340f;
    private const float ArcStart = -90f, ArcSweep = 280f;
    private const float BoltSoften = 0.01172f;
    private static readonly Vector2[] BoltPoints =
    [
        new(0.53172f, 0.33887f), new(0.39805f, 0.52256f), new(0.48867f, 0.52256f),
        new(0.46375f, 0.66113f), new(0.60195f, 0.47100f), new(0.51133f, 0.47100f),
    ];

    public static void Draw(CanvasDrawingSession? ds, float x, float y, float size, bool dark, Theme theme, bool hairline = true)
    {
        if (ds is null)
        {
            return;
        }
        var (top, bottom) = dark ? (0.14, 0.01) : (0.17, 0.02);
        var tile = CanvasGeometry.CreateRoundedRectangle(ds, x, y, size, size, size * 0.225f, size * 0.225f);
        using (var brush = new CanvasLinearGradientBrush(ds, Theme.Grey(top), Theme.Grey(bottom))
        {
            StartPoint = new Vector2(x, y),
            EndPoint = new Vector2(x, y + size),
        })
        {
            ds.FillGeometry(tile, brush);
        }

        using (var pb = new CanvasPathBuilder(ds))
        {
            var c = new Vector2(x + size / 2, y + size / 2);
            float r = RingRadius * size;
            float a = ArcStart * MathF.PI / 180;
            pb.BeginFigure(c + new Vector2(MathF.Cos(a), MathF.Sin(a)) * r);
            pb.AddArc(c, r, r, a, ArcSweep * MathF.PI / 180);
            pb.EndFigure(CanvasFigureLoop.Open);
            using var ring = CanvasGeometry.CreatePath(pb);
            // Keep the line visible at 24 points, where the true stroke would be under a point.
            ds.DrawGeometry(ring, Theme.Grey(1), Math.Max(1.1f, Stroke * size),
                new CanvasStrokeStyle { StartCap = CanvasCapStyle.Round, EndCap = CanvasCapStyle.Round });
        }

        var accent = Theme.Accent;
        using var bolt = CanvasGeometry.CreatePolygon(ds, BoltPoints.Select(p => new Vector2(x + p.X * size, y + p.Y * size)).ToArray());
        ds.FillGeometry(bolt, accent);
        ds.DrawGeometry(bolt, accent, BoltSoften * size, new CanvasStrokeStyle { LineJoin = CanvasLineJoin.Round });

        if (hairline)
        {
            // A hairline so the black tile keeps its edge on a dark card.
            ds.DrawRoundedRectangle(new Rect(x + 0.25, y + 0.25, size - 0.5, size - 0.5), size * 0.225f - 0.25f, size * 0.225f - 0.25f,
                theme.Ink_(0.16), 0.5f);
        }
    }
}
