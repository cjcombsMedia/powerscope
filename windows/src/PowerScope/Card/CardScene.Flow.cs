using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Brushes;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Geometry;
using PowerScope.Core.Model;
using Windows.Foundation;
using Windows.UI;

namespace PowerScope.Card;

/// <summary>
/// Distance travelled by the dots on each link. Integrated per frame, so a change in speed doesn't make
/// the dots jump.
/// </summary>
internal sealed class FlowPhases
{
    public float Adapter { get; private set; }
    public float Battery { get; private set; }
    public float Accessory { get; private set; }
    private double? _last;
    private double? _lastAccessory;

    /// <summary>Points per second for a link carrying <paramref name="watts"/>.</summary>
    public static float Speed(double watts) => watts < 0.05 ? 0 : (float)Math.Min(150, 16 + watts * 3.2);

    public static float Thickness(double watts) => (float)Math.Min(6.5, 2 + watts * 0.1);

    public void Advance(double now, float adapter, float battery)
    {
        float dt = (float)Math.Min(0.1, Math.Max(0, now - (_last ?? now)));
        _last = now;
        Adapter += adapter * dt;
        Battery += battery * dt;
    }

    public void AdvanceAccessory(double now, float speed)
    {
        float dt = (float)Math.Min(0.1, Math.Max(0, now - (_lastAccessory ?? now)));
        _lastAccessory = now;
        Accessory += speed * dt;
    }
}

internal sealed partial class CardScene
{
    private const float NodeSize = 40;
    private const float FlowHeight = 76;
    private const float NodeWidth = 90;

    /// <summary>Adapter → PC → Battery, with dots flowing along the links at a speed and weight set by the watts.</summary>
    private float Flow(float x, float y)
    {
        float inset = NodeSize / 2 + 12;
        float x0 = x + inset, x1 = x + ContentWidth / 2, x2 = x + ContentWidth - inset;
        float ly = y + NodeSize / 2;
        float gap = NodeSize / 2 + 5;
        bool connected = R.ExternalConnected == true;
        double? inW = connected ? R.IncomingW : 0;
        double batW = R.BatteryW ?? 0;

        bool flowing = (connected && inW is double i && i > 0.05) || (R.HasBattery && R.BatteryW is not null && Math.Abs(batW) > PowerSnapshot.IdleWatts);
        bool batteryFlowing = Math.Abs(batW) > PowerSnapshot.IdleWatts && R.HasBattery;
        bool inKnown = connected && inW is not null;
        bool batKnown = R.BatteryW is not null && R.HasBattery;
        var batColor = batW < 0 ? Theme.Discharge : Theme.Charge;
        Moving(ds =>
        {
            if (!Anim.Frozen)
            {
                _phases.Advance(Anim.Now, FlowPhases.Speed(inW ?? 0), FlowPhases.Speed(Math.Abs(batW)));
            }
            DrawLink(ds, new Vector2(x0 + gap, ly), new Vector2(x1 - gap, ly), inW, Theme.Inflow, false, _phases.Adapter, inKnown);
            DrawLink(ds, new Vector2(x1 + gap, ly), new Vector2(x2 - gap, ly), batteryFlowing ? Math.Abs(batW) : 0,
                batColor, batW < 0, _phases.Battery, batKnown);
            return flowing && !Anim.Frozen;
        });

        string adapterValue = !connected ? "unplugged" : R.IncomingW is double w ? Format.Watts(w) + " W" : "n/a";
        Node("node-adapter", x0, y, Icon.Plug, Theme.Inflow, connected, "Adapter", adapterValue);
        // Windows doesn't measure the whole PC on the adapter; the processor's own meter is the next best, labeled as such.
        Node("node-pc", x1, y, Icon.Laptop, Theme.SystemBlue, true, "PC",
            R.SystemLoadW is double s ? Format.Watts(s) + " W" : R.CpuPackageW is double cpu ? "CPU " + Format.Watts(cpu) + " W" : "n/a");
        string batteryValue = !R.HasBattery ? "none" : R.BatteryW is double b ? Format.SignedWatts(b) + " W" : "n/a";
        Node("node-battery", x2, y, BatteryNodeIcon, BatteryTint, R.HasBattery, "Battery", batteryValue);
        return FlowHeight;
    }

    private Icon BatteryNodeIcon
    {
        get
        {
            if (R.ChargePercent is not double p)
            {
                return Icon.Battery0;
            }
            if ((R.BatteryW ?? 0) > PowerSnapshot.IdleWatts)
            {
                return Icon.BatteryBolt;
            }
            return p switch
            {
                < 13 => Icon.Battery0,
                < 38 => Icon.Battery25,
                < 63 => Icon.Battery50,
                < 88 => Icon.Battery75,
                _ => Icon.Battery100,
            };
        }
    }

    private Color BatteryTint => (R.BatteryW ?? 0) < -PowerSnapshot.IdleWatts ? Theme.Discharge : Theme.Charge;

    private void Node(string key, float cx, float y, Icon icon, Color tint, bool active, string name, string value)
    {
        var center = new Vector2(cx, y + NodeSize / 2);
        if (_ds is { } ds)
        {
            using (var fill = new CanvasRadialGradientBrush(ds, Theme.WithAlpha(tint, active ? 0.32 : 0.08), Theme.WithAlpha(tint, active ? 0.12 : 0.04)))
            {
                // RadialGradient(center: .topLeading, endRadius: nodeSize)
                fill.Center = new Vector2(cx - NodeSize / 2, y);
                fill.RadiusX = fill.RadiusY = NodeSize;
                ds.FillCircle(center, NodeSize / 2, fill);
            }
            ds.DrawCircle(center, NodeSize / 2 - 0.5f, Theme.WithAlpha(tint, active ? 0.55 : 0.18), 1);
        }
        if (active)
        {
            Symbol(icon, center.X, center.Y, 16, tint, gradient: true);
        }
        else
        {
            Symbol(icon, center.X, center.Y, 16, Theme.Tertiary);
        }
        var nameStyle = new TextStyle(10, Weight.Medium);
        var valueStyle = new TextStyle(12, Weight.Semibold, Tabular: true);
        float ny = y + NodeSize + 4;
        CenteredText(name, nameStyle, cx, ny, Theme.Secondary);
        float vw = RollingText.Measure(_text, value, valueStyle);
        Rolling.Draw(_ds, Anim, _text, key, value, valueStyle, cx - vw / 2, ny + Text.LineHeight(nameStyle), Theme.Primary, 6);
    }

    private const float DotSpacing = 13;

    private void DrawLink(CanvasDrawingSession ds, Vector2 from, Vector2 to, double? watts, Color color, bool reversed, float phase, bool known)
    {
        double w = watts ?? 0;
        bool active = known && w > 0.05;
        float thickness = FlowPhases.Thickness(w);
        var round = new CanvasStrokeStyle { StartCap = CanvasCapStyle.Round, EndCap = CanvasCapStyle.Round };
        if (!active)
        {
            var style = known
                ? round
                : new CanvasStrokeStyle
                {
                    StartCap = CanvasCapStyle.Round,
                    EndCap = CanvasCapStyle.Round,
                    DashCap = CanvasCapStyle.Round,
                    // [3, 4] points, in units of the 2-point line width
                    CustomDashStyle = [1.5f, 2f],
                };
            ds.DrawLine(from, to, Theme.Ink_(0.14), 2, style);
            return;
        }
        // Track, then the colored channel.
        ds.DrawLine(from, to, Theme.Ink_(0.07), thickness + 4, round);
        using (var channel = new CanvasLinearGradientBrush(ds, Theme.WithAlpha(color, reversed ? 0.6 : 0.25), Theme.WithAlpha(color, reversed ? 0.25 : 0.6))
        {
            StartPoint = from,
            EndPoint = to,
        })
        {
            ds.DrawLine(from, to, channel, thickness, round);
        }

        float length = to.X - from.X;
        float radius = thickness * 0.32f + 1.3f;
        float d = phase % DotSpacing;
        using var list = new CanvasCommandList(ds);
        using (var dots = list.CreateDrawingSession())
        {
            for (; d < length; d += DotSpacing)
            {
                float px = reversed ? to.X - d : from.X + d;
                // Fade dots in and out at the ends of the link.
                float edge = Math.Min(d, length - d);
                float alpha = Math.Min(1, edge / 10);
                dots.FillCircle(px, from.Y, radius, Theme.Grey(1, 0.92 * alpha));
            }
        }
        using var glow = new ShadowEffect { Source = list, BlurAmount = 1.5f, ShadowColor = Theme.WithAlpha(color, 0.9) };
        ds.DrawImage(glow);
        ds.DrawImage(list);
    }
}
