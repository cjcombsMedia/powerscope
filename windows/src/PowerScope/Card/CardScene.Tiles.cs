using System.Globalization;
using System.Numerics;
using Microsoft.Graphics.Canvas.Brushes;
using PowerScope.Core.Model;
using Windows.Foundation;
using Windows.UI;

namespace PowerScope.Card;

/// <summary>A tile's value: a number with its unit, a short phrase, a dash (known to be nothing), or not reported.</summary>
internal abstract record TileValue
{
    public sealed record Number(string Value, string? Unit) : TileValue;
    public sealed record Phrase(string Text) : TileValue;
    public sealed record Dash : TileValue;
    public sealed record Unavailable : TileValue;

    public const string UnavailableText = "Not available on this PC";
}

internal sealed partial class CardScene
{
    // MARK: Tiles

    private float Tiles(float x, float y)
    {
        float w3 = (ContentWidth - 16) / 3, w2 = (ContentWidth - 8) / 2;
        var (inValue, inCaption) = Incoming;
        var (sysValue, sysCaption) = SystemTile;
        var (batValue, batCaption) = BatteryTile;
        var (chValue, chCaption) = ChargerTile;
        var (timeTitle, timeValue, timeCaption) = TimeTile;

        var row1 = new (string Key, string Title, Icon Icon, Color Tint, TileValue Value, string? Caption)[]
        {
            ("incoming", "Incoming", Icon.Plug, Theme.Inflow, inValue, inCaption),
            ("system", "System", Icon.Laptop, Theme.SystemBlue, sysValue, sysCaption),
            ("battery", "Battery", BatteryTileIcon, BatteryTileTint, batValue, batCaption),
        };
        var row2 = new (string Key, string Title, Icon Icon, Color Tint, TileValue Value, string? Caption)[]
        {
            ("charger", "Charger", Icon.Bolt, Theme.Charger, chValue, chCaption),
            ("time", timeTitle, Icon.Hourglass, Theme.Time, timeValue, timeCaption),
        };
        float h1 = row1.Max(t => TileHeight(t.Value, t.Caption, w3));
        float h2 = row2.Max(t => TileHeight(t.Value, t.Caption, w2));
        for (int i = 0; i < 3; i++)
        {
            var t = row1[i];
            MetricTile(t.Key, x + i * (w3 + 8), y, w3, h1, t.Title, t.Icon, t.Tint, t.Value, t.Caption);
        }
        for (int i = 0; i < 2; i++)
        {
            var t = row2[i];
            MetricTile(t.Key, x + i * (w2 + 8), y + h1 + 8, w2, h2, t.Title, t.Icon, t.Tint, t.Value, t.Caption);
        }
        return h1 + 8 + h2;
    }

    private (TileValue, string?) Incoming => R.ExternalConnected switch
    {
        false => (new TileValue.Number("0.0", "W"), "on battery"),
        _ => (R.IncomingW is double w ? new TileValue.Number(Format.Watts(w), "W") : new TileValue.Unavailable(), "from adapter"),
    };

    private (TileValue, string?) SystemTile =>
        R.SystemLoadW is double s ? (new TileValue.Number(Format.Watts(s), "W"), "PC is using")
        : R.CpuPackageW is double cpu ? (new TileValue.Number(Format.Watts(cpu), "W"), "CPU package only")
        : (new TileValue.Unavailable(), null);

    private (TileValue, string?) BatteryTile
    {
        get
        {
            if (!R.HasBattery)
            {
                return (new TileValue.Dash(), "no battery");
            }
            if (R.BatteryW is not double w)
            {
                return (new TileValue.Unavailable(), null);
            }
            string caption = w > PowerSnapshot.IdleWatts ? "charging" : w < -PowerSnapshot.IdleWatts ? "discharging" : "idle";
            return (new TileValue.Number(Format.SignedWatts(w), "W"), caption);
        }
    }

    private Icon BatteryTileIcon => R.BatteryW is double w && w > PowerSnapshot.IdleWatts ? Icon.BatteryBolt : Icon.Battery50;

    private Color BatteryTileTint => R.BatteryW is double w && w < -PowerSnapshot.IdleWatts ? Theme.Discharge : Theme.Charge;

    private (TileValue, string?) ChargerTile
    {
        get
        {
            if (R.ExternalConnected == false)
            {
                return (new TileValue.Dash(), "not plugged in");
            }
            if (R.Adapter?.RatedW is not double rated)
            {
                return (new TileValue.Unavailable(), null);
            }
            double? v = R.Port?.NegotiatedVoltage ?? R.Adapter?.Voltage;
            double? a = R.Port?.NegotiatedCurrent ?? R.Adapter?.Current;
            string caption = v is double vv && a is double aa ? $"{Format.Volts(vv)} · {Format.Amps(aa)}" : "rated";
            return (new TileValue.Number(Format.Rating(rated), "W"), caption);
        }
    }

    private (string Title, TileValue Value, string? Caption) TimeTile
    {
        get
        {
            static TileValue Minutes(int? m)
            {
                if (m is not int minutes)
                {
                    return new TileValue.Phrase("Calculating…");
                }
                var (value, unit) = Format.Duration(minutes);
                return new TileValue.Number(value, unit);
            }
            return R.State switch
            {
                PowerState.Charging => ("To Full", Minutes(R.MinutesToFull), "until 100%"),
                PowerState.OnBattery => ("Remaining", Minutes(R.MinutesToEmpty), "on battery"),
                PowerState.DrainingOnAdapter => ("Remaining", Minutes(R.MinutesToEmpty), "at this rate"),
                PowerState.Holding or PowerState.Full => ("Time", new TileValue.Dash(), "on adapter"),
                PowerState.NoBattery => ("Time", new TileValue.Dash(), "no battery"),
                _ => ("Time", new TileValue.Unavailable(), null),
            };
        }
    }

    private static readonly TextStyle TileValueStyle = new(19, Weight.Semibold, Tabular: true);
    private static readonly TextStyle TileUnitStyle = new(11, Weight.Medium);
    private static readonly TextStyle CaptionStyle = new(10);

    private float TileHeight(TileValue value, string? caption, float width)
    {
        float header = Text.LineHeight(new TextStyle(9, Weight.Semibold));
        float body = value switch
        {
            TileValue.Number => Text.LineHeight(TileValueStyle),
            TileValue.Phrase => Text.LineHeight(new TextStyle(12, Weight.Medium)) + 6,
            TileValue.Dash => Text.LineHeight(TileValueStyle),
            _ => _text.Height(TileValue.UnavailableText, CaptionStyle, width - 20),
        };
        float h = header + 3 + body;
        if (value is not TileValue.Unavailable && caption is not null)
        {
            h += 3 + Text.LineHeight(CaptionStyle);
        }
        return Math.Max(52, h) + 16;
    }

    private void MetricTile(string key, float x, float y, float w, float h, string title, Icon icon, Color tint, TileValue value, string? caption)
    {
        TileBackground(new Rect(x, y, w, h));
        float ix = x + 10, iw = w - 20;
        float cy = y + 8;
        cy += TileHeader(ix, cy, icon, tint, title) + 3;
        bool showCaption = caption is not null;
        switch (value)
        {
            case TileValue.Number(var number, var unit):
                {
                    var style = TileValueStyle;
                    float unitW = unit is null ? 0 : 2 + _text.Width(unit, TileUnitStyle);
                    float numberW = RollingText.Measure(_text, number, style);
                    if (numberW + unitW > iw)
                    {
                        // .lineLimit(1).minimumScaleFactor(0.7)
                        float scale = Math.Max(0.7f, iw / (numberW + unitW));
                        style = style with { Size = style.Size * scale };
                        numberW = RollingText.Measure(_text, number, style);
                    }
                    Rolling.Draw(_ds, Anim, _text, "tile-" + key, number, style, ix, cy, Theme.Primary, 9);
                    if (unit is not null)
                    {
                        float baseline = cy + Text.Baseline(style);
                        _text.Draw(_ds, unit, TileUnitStyle, ix + numberW + 2, baseline - Text.Baseline(TileUnitStyle), Theme.Secondary);
                    }
                    cy += Text.LineHeight(TileValueStyle);
                    break;
                }
            case TileValue.Phrase(var phrase):
                _text.Draw(_ds, phrase, new TextStyle(12, Weight.Medium), ix, cy + 3, Theme.Secondary);
                cy += Text.LineHeight(new TextStyle(12, Weight.Medium)) + 6;
                break;
            case TileValue.Dash:
                _text.Draw(_ds, "—", TileValueStyle with { Tabular = false }, ix, cy, Theme.Tertiary);
                cy += Text.LineHeight(TileValueStyle);
                break;
            default:
                _text.DrawWrapped(_ds, TileValue.UnavailableText, CaptionStyle, ix, cy, iw, Theme.Secondary);
                showCaption = false;
                break;
        }
        if (showCaption)
        {
            _text.Draw(_ds, _text.Truncate(caption!, CaptionStyle, iw), CaptionStyle, ix, cy + 3, Theme.Tertiary);
        }
    }

    // MARK: Connection badge

    private float ConnectionBadge(float x, float y)
    {
        bool connected = R.ExternalConnected == true;
        string title = BadgeTitle;
        string? subtitle = BadgeSubtitle;
        string? note = BadgeNote;
        var titleStyle = new TextStyle(13, Weight.Semibold);
        var subStyle = new TextStyle(11);
        var noteStyle = new TextStyle(10);
        float textX = x + 12 + 42 + 12;
        float textW = ContentWidth - 12 - 42 - 12 - 12;
        float textH = Text.LineHeight(titleStyle)
            + (subtitle is null ? 0 : 2 + Text.LineHeight(subStyle))
            + (note is null ? 0 : 2 + _text.Height(note, noteStyle, textW));
        float h = Math.Max(42, textH) + 20;
        TileBackground(new Rect(x, y, ContentWidth, h));

        // The drawn connector: on Windows the port isn't reported, so it's the plug in a ring.
        var tint = connected ? Theme.Inflow : Theme.Secondary;
        var center = new Vector2(x + 12 + 21, y + h / 2);
        if (_ds is { } ds)
        {
            using (var fill = new CanvasRadialGradientBrush(ds, Theme.WithAlpha(tint, connected ? 0.3 : 0.08), Theme.WithAlpha(tint, connected ? 0.1 : 0.03)))
            {
                fill.Center = center - new Vector2(21, 21);
                fill.RadiusX = fill.RadiusY = 46;
                ds.FillCircle(center, 21, fill);
            }
            ds.DrawCircle(center, 20.5f, Theme.WithAlpha(tint, connected ? 0.45 : 0.15), 1);
        }
        if (connected)
        {
            Symbol(Icon.Plug, center.X, center.Y, 17, tint, gradient: true);
        }
        else
        {
            Symbol(Icon.Plug, center.X, center.Y, 17, Theme.Tertiary);
        }

        float ty = y + (h - textH) / 2;
        _text.Draw(_ds, title, titleStyle, textX, ty, Theme.Primary);
        ty += Text.LineHeight(titleStyle);
        if (subtitle is not null)
        {
            _text.Draw(_ds, _text.Truncate(subtitle, subStyle, textW), subStyle, textX, ty + 2, Theme.Secondary);
            ty += 2 + Text.LineHeight(subStyle);
        }
        if (note is not null)
        {
            _text.DrawWrapped(_ds, note, noteStyle, textX, ty + 2, textW, Theme.Tertiary);
        }
        return h;
    }

    private string BadgeTitle
    {
        get
        {
            if (R.ExternalConnected == false)
            {
                return "Not plugged in";
            }
            return R.Adapter is null ? (R.ExternalConnected == true ? "Power adapter connected" : "Power source") : "Power adapter connected";
        }
    }

    private string? BadgeSubtitle
    {
        get
        {
            if (R.ExternalConnected == false)
            {
                return "Running on the battery";
            }
            if (R.Adapter?.Name is string name)
            {
                return name;
            }
            if (R.Adapter?.RatedW is double w)
            {
                return $"{Format.Rating(w)} W power source";
            }
            return R.ExternalConnected == true ? "AC power" : null;
        }
    }

    private string? BadgeNote =>
        R.ExternalConnected == false ? null : R.Port is null ? "Windows doesn't report which port is charging." : null;

    // MARK: Health strip

    private float HealthStrip(float x, float y)
    {
        float itemW = ContentWidth / 3;
        var items = new (Icon Icon, Color Tint, string Title, string? Value, string? Detail)[]
        {
            (Icon.Cycle, Theme.SystemBlue, "Cycles", R.CycleCount?.ToString(CultureInfo.InvariantCulture),
                R.DesignCycleCount is int rated ? $"of {rated} rated" : null),
            // The full-charge estimate can drift past design capacity on a new battery; capped like Windows does.
            (Icon.Heart, Theme.HealthPink, "Health",
                R.HealthPercent is double hp ? Format.OneDecimal(Math.Min(100, hp)) + "%" : null, CapacityDetail),
            (Icon.Thermometer, Theme.Discharge, "Temp",
                R.TemperatureC is double c ? Format.OneDecimal(c) + " °C" : null,
                R.TemperatureF is double f ? Format.OneDecimal(f) + " °F" : null),
        };
        var header = new TextStyle(9, Weight.Semibold);
        var valueStyle = new TextStyle(15, Weight.Semibold, Tabular: true);
        var detailStyle = new TextStyle(9.5f, Tabular: true);
        float ItemHeight((Icon, Color, string, string? Value, string? Detail) item) =>
            Text.LineHeight(header) + 2 + (item.Value is null
                ? _text.Height(TileValue.UnavailableText, detailStyle, itemW - 8)
                : Text.LineHeight(valueStyle) + (item.Detail is null ? 0 : 2 + Text.LineHeight(detailStyle)));
        float contentH = items.Max(ItemHeight);
        float h = Math.Max(contentH, 42) + 18;
        TileBackground(new Rect(x, y, ContentWidth, h));

        for (int i = 0; i < 3; i++)
        {
            var (icon, tint, title, value, detail) = items[i];
            float ix = x + i * itemW + 4, iw = itemW - 8;
            float cy = y + 9;
            cy += TileHeader(ix, cy, icon, tint, title, centered: true, width: iw) + 2;
            if (value is not null)
            {
                float vw = RollingText.Measure(_text, value, valueStyle);
                Rolling.Draw(_ds, Anim, _text, "health-" + title, value, valueStyle, ix + (iw - vw) / 2, cy, Theme.Primary, 7);
                cy += Text.LineHeight(valueStyle);
                if (detail is not null)
                {
                    string shown = _text.Truncate(detail, detailStyle, iw);
                    CenteredText(shown, detailStyle, ix + iw / 2, cy + 2, Theme.Tertiary);
                }
            }
            else
            {
                _text.DrawWrapped(_ds, TileValue.UnavailableText, detailStyle, ix, cy, iw, Theme.Secondary,
                    Microsoft.Graphics.Canvas.Text.CanvasHorizontalAlignment.Center);
            }
            if (i > 0)
            {
                _ds?.FillRectangle(x + i * itemW - 0.25f, y + 9 + 2, 0.5f, 40, Theme.Ink_(0.08));
            }
        }
        return h;
    }

    private string? CapacityDetail =>
        R.FullChargeCapacity is int full && R.DesignCapacity is int design
            ? $"{Format.Whole(full)} / {Format.Whole(design)} mWh"
            : null;
}
