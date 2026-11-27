using System.Globalization;
using PowerScope.Core.Model;
using Windows.Foundation;
using Windows.UI;

namespace PowerScope.Card;

/// <summary>
/// The settings page, laid out like the Mac's SettingsView. Its controls (segmented pickers, sliders,
/// switches, link buttons) are drawn in the Mac's style so the page matches the card around it.
/// </summary>
internal sealed partial class CardScene
{
    public static readonly double[] PollChoices = [1, 2, 3, 5, 10];

    private Color ControlAccent => Theme.IsDark ? Theme.Colors(10, 132, 255) : Theme.Colors(0, 122, 255);

    private float Settings(float x, float y, float minHeight, bool interactive)
    {
        float top = y;
        float w = ContentWidth;

        // Title and Done
        var titleStyle = new TextStyle(17, Weight.Semibold);
        var doneStyle = new TextStyle(12, Weight.Semibold);
        float doneW = _text.Width("Done", doneStyle) + 24;
        float doneH = Text.LineHeight(doneStyle) + 10;
        float rowH = Math.Max(Text.LineHeight(titleStyle), doneH);
        _text.Draw(_ds, "Settings", titleStyle, x, y + (rowH - Text.LineHeight(titleStyle)) / 2, Theme.Primary);
        var done = new Rect(x + w - doneW, y + (rowH - doneH) / 2, doneW, doneH);
        Capsule(done, Theme.WithAlpha(Theme.SystemBlue, 0.2));
        _text.Draw(_ds, "Done", doneStyle, (float)done.X + 12, (float)done.Y + 5, Theme.SystemBlue);
        if (interactive)
        {
            Hits.Add(new Hit(done, "done"));
        }
        y += rowH + 14;

        // Refresh every
        y += Section(x, y, w, "Refresh every", Icon.ClockArrows, (cx, cy, cw) =>
        {
            var labels = PollChoices.Select(c => string.Create(CultureInfo.InvariantCulture, $"{(int)c} s")).ToArray();
            int selected = Array.IndexOf(PollChoices, _in.PollInterval);
            return Segmented("poll", cx, cy, cw, labels, selected, interactive);
        }) + 14;

        // Charge colors
        y += Section(x, y, w, "Charge colors", Icon.Palette, (cx, cy, cw) =>
        {
            float start = cy;
            ThresholdBar(cx, cy, cw);
            cy += 8 + 8;
            cy += ThresholdRow("green", cx, cy, cw, "Green above", _in.Colors.GreenAbove, Theme.Green,
                ChargeColors.GreenMin, ChargeColors.GreenMax, interactive) + 8;
            cy += ThresholdRow("red", cx, cy, cw, "Red below", _in.Colors.RedBelow, Theme.Red,
                ChargeColors.RedMin, ChargeColors.RedMax, interactive);
            if (_in.Colors != ChargeColors.Standard)
            {
                cy += 8;
                cy += LinkButton("reset-colors", cx, cy, "Reset to 50% / 20%", interactive);
            }
            return cy - start;
        }) + 14;

        // Taskbar (the Mac's menu bar section)
        y += Section(x, y, w, "Taskbar", Icon.Taskbar, (cx, cy, cw) =>
        {
            float start = cy;
            cy += Switch("show-percentage", cx, cy, cw, "Show percentage on the battery icon", _in.ShowPercentage, interactive) + 8;
            cy += Switch("hide-windows-battery", cx, cy, cw, "Hide the Windows battery icon", _in.HideWindowsBattery, interactive);
            var note = new TextStyle(10.5f);
            string text = _in.TaskbarError ?? (_in.ExplorerRestartPending
                ? "Windows applies this when Explorer restarts (the taskbar blinks for a moment)."
                : "Uses Windows' own “Remove the battery meter” setting, so only this battery shows.");
            cy += 7;
            _text.DrawWrapped(_ds, text, note, cx, cy, cw, _in.TaskbarError is null ? Theme.Secondary : Theme.Discharge);
            cy += _text.Height(text, note, cw);
            if (_in.ExplorerRestartPending)
            {
                cy += 6;
                cy += LinkButton("restart-explorer", cx, cy, "Restart Explorer now", interactive);
            }
            return cy - start;
        }) + 14;

        // Pop-out animation
        y += Section(x, y, w, "Pop-out animation", Icon.Wand, (cx, cy, cw) =>
        {
            float start = cy;
            cy += Segmented("animation", cx, cy, cw, ["Genie", "Spring"], _in.Animation == AnimationStyle.Genie ? 0 : 1, interactive);
            string note = _in.Animation == AnimationStyle.Genie
                ? "Pours out of the taskbar icon, like minimize. Shift-click the icon for slow motion."
                : "Springs out of the icon from 10% size and fades in.";
            var style = new TextStyle(10.5f);
            cy += 7;
            _text.DrawWrapped(_ds, note, style, cx, cy, cw, Theme.Secondary);
            cy += _text.Height(note, style, cw);
            return cy - start;
        }) + 14;

        // Startup
        y += Section(x, y, w, "Startup", Icon.Power, (cx, cy, cw) =>
        {
            float start = cy;
            cy += Switch("launch-at-login", cx, cy, cw, "Launch at sign-in", _in.LaunchAtLogin, interactive);
            if (_in.LoginError is string error)
            {
                var style = new TextStyle(10.5f);
                cy += 7;
                _text.DrawWrapped(_ds, error, style, cx, cy, cw, Theme.Discharge);
                cy += _text.Height(error, style, cw);
            }
            return cy - start;
        }) + 14;

        // Footer, pinned to the bottom (Spacer(minLength: 0) above it).
        var footer = new TextStyle(10.5f);
        var quitStyle = new TextStyle(11, Weight.Medium);
        float footerH = Math.Max(Text.LineHeight(footer), Text.LineHeight(quitStyle));
        float footerY = Math.Max(y, top + minHeight - footerH);
        _text.Draw(_ds, $"{BrandName} {_in.Version}", footer, x, footerY + (footerH - Text.LineHeight(footer)) / 2, Theme.Tertiary);
        string quit = $"Quit {BrandName}";
        float quitW = _text.Width(quit, quitStyle);
        _text.Draw(_ds, quit, quitStyle, x + w - quitW, footerY + (footerH - Text.LineHeight(quitStyle)) / 2, Theme.Secondary);
        if (interactive)
        {
            Hits.Add(new Hit(new Rect(x + w - quitW - 4, footerY - 3, quitW + 8, footerH + 6), "quit"));
        }
        return footerY + footerH - top;
    }

    /// <summary>A settings section: a labeled tile with 12 points of padding.</summary>
    private float Section(float x, float y, float w, string title, Icon icon, Func<float, float, float, float> content)
    {
        var label = new TextStyle(11, Weight.Semibold);
        float labelH = Text.LineHeight(label);
        // Measure first, so the tile can be drawn under the content.
        var ds = _ds;
        _ds = null;
        var hits = Hits.Count;
        float contentH = content(x + 12, y + 12 + labelH + 7, w - 24);
        Hits.RemoveRange(hits, Hits.Count - hits);
        _ds = ds;
        float h = 12 + labelH + 7 + contentH + 12;
        TileBackground(new Rect(x, y, w, h));
        float iconW = Icons.Width(icon, 11);
        Symbol(icon, x + 12 + iconW / 2, y + 12 + labelH / 2, 11, Theme.Secondary);
        _text.Draw(_ds, title, label, x + 12 + iconW + 6, y + 12, Theme.Secondary);
        content(x + 12, y + 12 + labelH + 7, w - 24);
        return h;
    }

    /// <summary>A macOS segmented control (regular size): a recessed track with the choice raised in it.</summary>
    private float Segmented(string key, float x, float y, float w, string[] labels, int selected, bool interactive)
    {
        const float h = 22;
        var style = new TextStyle(12, Weight.Medium);
        float segW = w / labels.Length;
        if (_ds is { } ds)
        {
            ds.FillRoundedRectangle(new Rect(x, y, w, h), 6, 6, Theme.Ink_(Theme.IsDark ? 0.1 : 0.06));
            double shown = Anim.Value("seg-" + key, Math.Max(0, selected), Motion.EaseInOut(0.2));
            var thumb = new Rect(x + 2 + shown * segW, y + 2, segW - 4, h - 4);
            if (selected >= 0)
            {
                ds.FillRoundedRectangle(new Rect(thumb.X, thumb.Y + 0.5, thumb.Width, thumb.Height), 4.5f, 4.5f, Theme.Grey(0, Theme.IsDark ? 0.3 : 0.08));
                ds.FillRoundedRectangle(thumb, 4.5f, 4.5f, Theme.IsDark ? Theme.Grey(0.42, 0.9) : Theme.Grey(1));
            }
            for (int i = 1; i < labels.Length; i++)
            {
                bool nextToThumb = i == selected || i == selected + 1;
                if (!nextToThumb)
                {
                    ds.FillRectangle(x + i * segW - 0.25f, y + 5, 0.5f, h - 10, Theme.Ink_(0.15));
                }
            }
        }
        for (int i = 0; i < labels.Length; i++)
        {
            CenteredText(labels[i], style, x + segW * i + segW / 2, y + (h - Text.LineHeight(style)) / 2,
                i == selected ? Theme.Primary : Theme.Ink_(Theme.IsDark ? 0.8 : 0.75));
            if (interactive)
            {
                Hits.Add(new Hit(new Rect(x + segW * i, y, segW, h), key, Value: i));
            }
        }
        return h;
    }

    /// <summary>A small macOS switch with its label to the left (Toggle with .switch style, .controlSize(.small)).</summary>
    private float Switch(string key, float x, float y, float w, string label, bool on, bool interactive)
    {
        var style = new TextStyle(12);
        float labelH = Text.LineHeight(style);
        const float sw = 32, sh = 18;
        float h = Math.Max(labelH, sh);
        _text.Draw(_ds, label, style, x, y + (h - labelH) / 2, Theme.Primary);
        var track = new Rect(x + w - sw, y + (h - sh) / 2, sw, sh);
        double t = Anim.Value("switch-" + key, on ? 1 : 0, Motion.EaseInOut(0.2));
        if (_ds is { } ds)
        {
            var off = Theme.Ink_(Theme.IsDark ? 0.18 : 0.1);
            ds.FillRoundedRectangle(track, sh / 2, sh / 2, Theme.Mix(off, ControlAccent, t));
            float knob = sh - 4;
            float kx = (float)(track.X + 2 + (sw - knob - 4) * t);
            ds.FillCircle(kx + knob / 2, (float)track.Y + sh / 2 + 0.5f, knob / 2, Theme.Grey(0, 0.18));
            ds.FillCircle(kx + knob / 2, (float)track.Y + sh / 2, knob / 2, Theme.IsDark ? Theme.Grey(0.88) : Theme.Grey(1));
        }
        if (interactive)
        {
            Hits.Add(new Hit(new Rect(x, y, w, h), key, Value: on ? 0 : 1));
        }
        return h;
    }

    /// <summary>"● Green above ──●── 50%"</summary>
    private float ThresholdRow(string key, float x, float y, float w, string title, double value, Color color, double min, double max, bool interactive)
    {
        var style = new TextStyle(11.5f);
        var valueStyle = new TextStyle(11.5f, Weight.Semibold, Tabular: true);
        float h = Math.Max(Text.LineHeight(style), 16);
        float cy = y + h / 2;
        _ds?.FillCircle(x + 3.5f, cy, 3.5f, color);
        _text.Draw(_ds, title, style, x + 7 + 8, cy - Text.LineHeight(style) / 2, Theme.Primary);
        string pct = string.Create(CultureInfo.InvariantCulture, $"{(int)value}%");
        _text.Draw(_ds, pct, valueStyle, x + w - _text.Width(pct, valueStyle), cy - Text.LineHeight(valueStyle) / 2, Theme.Primary);

        float sx = x + 7 + 8 + 78 + 8, sw = w - (7 + 8 + 78 + 8) - 8 - 34;
        double shown = Anim.Value("slider-" + key, value, Motion.EaseInOut(0.12));
        double f = (shown - min) / (max - min);
        if (_ds is { } ds)
        {
            ds.FillRoundedRectangle(new Rect(sx, cy - 2, sw, 4), 2, 2, Theme.Ink_(Theme.IsDark ? 0.18 : 0.12));
            ds.FillRoundedRectangle(new Rect(sx, cy - 2, sw * f, 4), 2, 2, ControlAccent);
            float kx = sx + (float)(sw * f);
            ds.FillCircle(kx, cy + 0.6f, 7.5f, Theme.Grey(0, 0.2));
            ds.FillCircle(kx, cy, 7, Theme.IsDark ? Theme.Grey(0.88) : Theme.Grey(1));
            ds.DrawCircle(kx, cy, 6.75f, Theme.Grey(0, 0.12), 0.5f);
        }
        if (interactive)
        {
            Hits.Add(new Hit(new Rect(sx - 8, y - 2, sw + 16, h + 4), "slider-" + key) { Value = 0 });
            SliderTracks[key] = (sx, sw, min, max);
        }
        return h;
    }

    /// <summary>Slider geometry from the last frame, for dragging.</summary>
    public Dictionary<string, (float X, float Width, double Min, double Max)> SliderTracks { get; } = [];

    /// <summary>0–100% split into the red, yellow and green zones.</summary>
    private void ThresholdBar(float x, float y, float w)
    {
        double green = Anim.Value("bar-green", _in.Colors.GreenAbove, Motion.SpringOf(0.25, 0));
        double red = Anim.Value("bar-red", _in.Colors.RedBelow, Motion.SpringOf(0.25, 0));
        float redW = Math.Max(4, w * (float)red / 100 - 1);
        float yellowW = Math.Max(4, w * (float)(green - red) / 100 - 2);
        Capsule(new Rect(x, y, redW, 8), Theme.Red);
        Capsule(new Rect(x + redW + 2, y, yellowW, 8), Theme.Yellow);
        float gx = x + redW + 2 + yellowW + 2;
        Capsule(new Rect(gx, y, Math.Max(4, x + w - gx), 8), Theme.Green);
    }

    private float LinkButton(string key, float x, float y, string text, bool interactive)
    {
        var style = new TextStyle(11);
        float tw = _text.Width(text, style);
        _text.Draw(_ds, text, style, x, y, ControlAccent);
        if (interactive)
        {
            Hits.Add(new Hit(new Rect(x - 2, y - 2, tw + 4, Text.LineHeight(style) + 4), key));
        }
        return Text.LineHeight(style);
    }
}
