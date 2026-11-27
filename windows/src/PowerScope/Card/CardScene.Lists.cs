using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Brushes;
using Microsoft.Graphics.Canvas.Geometry;
using PowerScope.Core.Model;
using Windows.Foundation;
using Windows.UI;

namespace PowerScope.Card;

internal sealed partial class CardScene
{
    private static readonly TimeSpan HistoryWindow = TimeSpan.FromSeconds(300);

    // MARK: Sparkline

    /// <summary>The last five minutes of incoming (adapter) and draw watts.</summary>
    private float Sparkline(float x, float y)
    {
        var history = _in.History;
        bool hasIncoming = history.Any(s => s.IncomingW is not null);
        bool hasDraw = history.Any(s => s.SystemLoadW is not null);
        // On the adapter Windows measures only the processor, so the draw line says what it is.
        string drawName = R.SystemLoadW is null && R.CpuPackageW is not null ? "CPU" : "Draw";
        double? peak = history.SelectMany(s => new[] { s.IncomingW, s.SystemLoadW }).Where(v => v is not null).Max();

        var label = new TextStyle(9, Weight.Semibold, 0.5f);
        var legendStyle = new TextStyle(9.5f, Weight.Medium);
        float headerH = Text.LineHeight(legendStyle);
        float h = 8 + headerH + 5 + 38 + 8;
        TileBackground(new Rect(x, y, ContentWidth, h));
        float ix = x + 10, iw = ContentWidth - 20;
        float cy = y + 8;
        _text.Draw(_ds, "LAST 5 MIN", label, ix, cy + (headerH - Text.LineHeight(label)) / 2, Theme.Secondary);

        // Right side, laid out right to left: peak, Draw, In (10 apart).
        float right = ix + iw;
        if (peak is double p)
        {
            string text = $"peak {Format.Watts(p)} W";
            var style = legendStyle with { Tabular = true };
            right -= _text.Width(text, style);
            _text.Draw(_ds, text, style, right, cy, Theme.Tertiary);
            right -= 10;
        }
        right = Legend(right, cy, drawName, Theme.SystemBlue, hasDraw, legendStyle) - 10;
        Legend(right, cy, "In", Theme.Inflow, hasIncoming, legendStyle);

        float chartY = cy + headerH + 5;
        var chart = new Rect(ix, chartY, iw, 38);
        if (_ds is { } ds)
        {
            // Redrawn only when a sample is added (or the look changes).
            string key = string.Create(System.Globalization.CultureInfo.InvariantCulture,
                $"{history.Count}|{(history.Count > 0 ? history[^1].Date.Ticks : 0)}|{(history.Count > 0 ? history[0].Date.Ticks : 0)}|{Theme.IsDark}|{chart.Width:0}");
            Cached(ds, "chart", key, new Rect(chart.X - 4, chart.Y - 4, chart.Width + 8, chart.Height + 8),
                s => DrawChart(s, chart, history, peak));
        }
        if (history.Count < 2)
        {
            CenteredText("Collecting…", new TextStyle(10), ix + iw / 2, chartY + (38 - Text.LineHeight(new TextStyle(10))) / 2, Theme.Tertiary);
        }
        else if (!hasIncoming && !hasDraw)
        {
            CenteredText(TileValue.UnavailableText, new TextStyle(10), ix + iw / 2, chartY + (38 - Text.LineHeight(new TextStyle(10))) / 2, Theme.Secondary);
        }
        return h;
    }

    /// <summary>Draws a legend entry ending at <paramref name="right"/>; returns its left edge.</summary>
    private float Legend(float right, float y, string name, Color color, bool available, TextStyle style)
    {
        string text = available ? name : name + " n/a";
        float tw = _text.Width(text, style);
        float left = right - tw - 4 - 10;
        Capsule(new Rect(left, y + Text.LineHeight(style) / 2 - 1.5, 10, 3), Theme.WithAlpha(color, available ? 1 : 0.3));
        _text.Draw(_ds, text, style, left + 14, y, Theme.Secondary);
        return left;
    }

    private void DrawChart(CanvasDrawingSession ds, Rect chart, IReadOnlyList<PowerSample> history, double? peak)
    {
        float w = (float)chart.Width, h = (float)chart.Height;
        float ox = (float)chart.X, oy = (float)chart.Y;
        // Grid: a dashed midline and the baseline.
        ds.DrawLine(ox, oy + h * 0.5f - 0.5f, ox + w, oy + h * 0.5f - 0.5f, Theme.Ink_(0.06), 0.5f,
            new CanvasStrokeStyle { CustomDashStyle = [4f, 6f] });
        ds.DrawLine(ox, oy + h - 0.5f, ox + w, oy + h - 0.5f, Theme.Ink_(0.12), 0.5f);
        if (history.Count < 2)
        {
            return;
        }
        var end = history[^1].Date;
        var start = end - HistoryWindow;
        double top = Math.Max(5, (peak ?? 0) * 1.18);
        Vector2 Point(PowerSample s, double watts) => new(
            ox + w * (float)((s.Date - start).TotalSeconds / HistoryWindow.TotalSeconds),
            oy + h - 1 - (h - 3) * (float)(watts / top));
        Series(ds, history.Where(s => s.SystemLoadW is not null).Select(s => Point(s, s.SystemLoadW!.Value)).ToList(),
            Theme.SystemBlue, 0.18, oy, h);
        Series(ds, history.Where(s => s.IncomingW is not null).Select(s => Point(s, s.IncomingW!.Value)).ToList(),
            Theme.Inflow, 0.28, oy, h);
    }

    private static void Series(CanvasDrawingSession ds, List<Vector2> points, Color color, double fill, float oy, float h)
    {
        if (points.Count < 2)
        {
            return;
        }
        // Gentle smoothing: quadratic curves through the midpoints.
        CanvasGeometry Build(bool closed)
        {
            using var pb = new CanvasPathBuilder(ds);
            pb.BeginFigure(points[0]);
            for (int i = 1; i < points.Count; i++)
            {
                var mid = (points[i - 1] + points[i]) / 2;
                pb.AddQuadraticBezier(points[i - 1], mid);
            }
            pb.AddLine(points[^1]);
            if (closed)
            {
                pb.AddLine(new Vector2(points[^1].X, oy + h));
                pb.AddLine(new Vector2(points[0].X, oy + h));
            }
            pb.EndFigure(closed ? CanvasFigureLoop.Closed : CanvasFigureLoop.Open);
            return CanvasGeometry.CreatePath(pb);
        }
        using (var area = Build(closed: true))
        using (var brush = new CanvasLinearGradientBrush(ds, Theme.WithAlpha(color, fill), Theme.WithAlpha(color, 0))
        {
            StartPoint = new Vector2(0, oy),
            EndPoint = new Vector2(0, oy + h),
        })
        {
            ds.FillGeometry(area, brush);
        }
        using (var line = Build(closed: false))
        {
            ds.DrawGeometry(line, color, 1.5f,
                new CanvasStrokeStyle { StartCap = CanvasCapStyle.Round, EndCap = CanvasCapStyle.Round, LineJoin = CanvasLineJoin.Round });
        }
        ds.FillCircle(points[^1], 2.5f, color);
    }

    // MARK: Top users

    /// <summary>The apps drawing the most power right now. On battery the heading says battery; on the adapter, energy.</summary>
    private float TopUsers(float x, float y)
    {
        bool onBattery = R.ExternalConnected == false;
        var runtime = BatteryRuntime.From(R);
        var tint = onBattery ? Theme.Discharge : Theme.Inflow;
        var top = _in.TopApps;
        float ix = x + 10, iw = ContentWidth - 20;

        var label = new TextStyle(9, Weight.Semibold, 0.5f);
        var small = new TextStyle(9.5f, Weight.Medium, Tabular: true);
        var runtimeStyle = new TextStyle(11, Tabular: true);
        float headerH = Text.LineHeight(small);
        string? runtimeText = runtime is null ? null : RuntimeText(runtime);
        float runtimeH = runtimeText is null ? 0 : _text.Height(runtimeText, runtimeStyle, iw - 16) + 2;
        float rowsH = top.Count == 0 ? 44 : top.Count * 18 + (top.Count - 1) * 6;
        float shownRowsH = (float)Anim.Value("top-rows-h", rowsH, Motion.NumberChange);
        float contentH = headerH + (runtimeText is null ? 0 : 6 + runtimeH) + 6 + shownRowsH;
        float h = 8 + contentH + 8;
        TileBackground(new Rect(x, y, ContentWidth, h));

        float cy = y + 8;
        _text.Draw(_ds, onBattery ? "USING THE MOST BATTERY" : "USING THE MOST ENERGY", label, ix, cy + (headerH - Text.LineHeight(label)) / 2, Theme.Secondary);
        if (_in.AppsWatts is double total)
        {
            string text = $"apps {Format.Watts(total)} W";
            _text.Draw(_ds, text, small, ix + iw - _text.Width(text, small), cy, Theme.Tertiary);
        }
        cy += headerH + 6;

        if (runtime is not null && runtimeText is not null)
        {
            var icon = runtime.IsBelowFloor ? Icon.Battery0 : runtime.OnBattery ? Icon.Battery25 : Icon.Plug;
            float lineH = Text.LineHeight(runtimeStyle);
            Symbol(icon, ix + 7, cy + lineH / 2, 10, runtime.IsBelowFloor ? Theme.Discharge : tint);
            FadedText("runtime", runtimeText, runtimeStyle, ix + 16 + 6 - 6, cy, Theme.Secondary, iw - 16);
            cy += runtimeH + 6;
        }

        if (top.Count == 0)
        {
            var style = new TextStyle(10);
            CenteredText("Measuring…", style, ix + iw / 2, cy + (44 - Text.LineHeight(style)) / 2, Theme.Tertiary);
            return h;
        }
        double peak = top[0].Watts;
        // Clip only while the list's height is easing to a new row count.
        using var clip = Math.Abs(shownRowsH - rowsH) > 0.5f ? _ds?.CreateLayer(1, new Rect(x, cy - 2, ContentWidth, shownRowsH + 4)) : null;
        foreach (var app in top)
        {
            double fraction = peak > 0 ? app.Watts / peak : 0;
            Row(app, ix, cy, iw, fraction, runtime?.MinutesSaved(app.Watts), tint);
            cy += 18 + 6;
        }
        return h;
    }

    private static string RuntimeText(BatteryRuntime runtime)
    {
        int floor = (int)BatteryRuntime.LowPercent;
        if (runtime.IsBelowFloor)
        {
            return $"Below {floor}% now.";
        }
        string time = Format.DurationPhrase(runtime.MinutesToLow);
        // On the adapter this is a what-if, and it has to read like one.
        return runtime.OnBattery
            ? $"Under {floor}% in about {time} at this rate."
            : $"On the adapter. If you unplugged, the battery would last about {time} before {floor}% at this draw.";
    }

    private void Row(AppEnergy app, float x, float y, float w, double fraction, int? saved, Color tint)
    {
        const float rowH = 18;
        float cy = y + rowH / 2;
        // Fades in when it joins the list.
        double appear = Anim.Value("row-in-" + app.Key, 1, Motion.NumberChange, from: 0);
        using var layer = appear < 1 ? _ds?.CreateLayer((float)appear) : null;
        if (_ds is { } ds)
        {
            if (app.Icon is { } bitmap)
            {
                ds.DrawImage(bitmap, new Rect(x, cy - 8, 16, 16));
            }
            else
            {
                Symbol(Icon.Gears, x + 8, cy, 11, Theme.Secondary);
            }
        }
        // Right to left: +min (44), watts (min 38), bar (48), then the name takes the rest.
        float savedRight = x + w;
        var savedStyle = new TextStyle(9.5f, Weight.Medium, Tabular: true);
        if (saved is int minutes)
        {
            string s = $"+{minutes} min";
            _text.Draw(_ds, s, savedStyle, savedRight - _text.Width(s, savedStyle), cy - Text.LineHeight(savedStyle) / 2, Theme.Tertiary);
        }
        Tooltip(new Rect(savedRight - 44, y, 44, rowH), $"Minutes gained before {(int)BatteryRuntime.LowPercent}% if this app were closed");

        var wattsStyle = new TextStyle(11, Weight.Semibold, Tabular: true);
        var unitStyle = new TextStyle(9, Weight.Medium);
        string watts = Format.Watts(app.Watts);
        float wattsRight = savedRight - 44 - 8;
        float unitW = _text.Width("W", unitStyle);
        float numW = RollingText.Measure(_text, watts, wattsStyle);
        float baseline = cy - Text.LineHeight(wattsStyle) / 2 + Text.Baseline(wattsStyle);
        _text.Draw(_ds, "W", unitStyle, wattsRight - unitW, baseline - Text.Baseline(unitStyle), Theme.Secondary);
        Rolling.Draw(_ds, Anim, _text, "row-w-" + app.Key, watts, wattsStyle, wattsRight - unitW - 2 - numW,
            cy - Text.LineHeight(wattsStyle) / 2, Theme.Primary, 6);
        float wattsLeft = wattsRight - Math.Max(38, unitW + 2 + numW);

        float barRight = wattsLeft - 8;
        float barLeft = barRight - 48;
        Capsule(new Rect(barLeft, cy - 2, 48, 4), Theme.Ink_(0.07));
        // Like the Mac, the bar steps to each new share; only rows joining or leaving the list animate.
        Capsule(new Rect(barLeft, cy - 2, Math.Max(3, 48 * fraction), 4), Theme.WithAlpha(tint, 0.85));

        var nameStyle = new TextStyle(11, Weight.Medium);
        float nameX = x + 16 + 8;
        float nameW = barLeft - 6 - nameX;
        _text.Draw(_ds, _text.Truncate(app.Name, nameStyle, nameW), nameStyle, nameX, cy - Text.LineHeight(nameStyle) / 2, Theme.Primary);
    }
}
