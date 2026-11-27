using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using PowerScope.Core.Motion;
using Windows.UI;

namespace PowerScope.Card;

/// <summary>
/// The Mac app's RollingText: text whose changed characters roll in. The old character slides out the
/// top, the new one slides up from below with a blur, staggered left to right (0.04 s apart, 0.35 s
/// each on an ease-in-out curve). Slots are numbered from the end, so decimals stay put when a digit is
/// added in front. At rest each character sits exactly where plain text would.
/// </summary>
internal sealed class RollingText
{
    private const double Duration = 0.35;
    private const double Stagger = 0.04;
    private const float BlurRadius = 2.5f;

    private readonly Dictionary<string, State> _states = [];
    private readonly HashSet<string> _seen = [];

    public void BeginFrame() => _seen.Clear();

    /// <summary>
    /// Set by the card for a still-image pass: characters in mid-roll are handed over as moving parts
    /// (drawn each frame over the cached image) instead of being baked into it.
    /// </summary>
    public Action<Func<CanvasDrawingSession, bool>>? Record { get; set; }

    /// <summary>Called when a character is mid-roll in an all-in-one pass, so frames keep coming.</summary>
    public Action? Moving { get; set; }

    public void EndFrame()
    {
        foreach (string key in _states.Keys.Where(k => !_seen.Contains(k)).ToList())
        {
            _states.Remove(key);
        }
    }

    public void Reset() => _states.Clear();

    /// <summary>Width the text takes at rest.</summary>
    public static float Measure(Text text, string value, TextStyle style)
    {
        float w = 0;
        foreach (char c in value)
        {
            w += text.Width(c.ToString(), style);
        }
        return w;
    }

    /// <summary>
    /// Draws <paramref name="value"/> with its top-left at (x, y). <paramref name="distance"/> is how far a
    /// character travels in points; negative rolls downward (for values that are falling).
    /// </summary>
    public float Draw(CanvasDrawingSession? ds, Animator anim, Text text, string key, string value, TextStyle style,
        float x, float y, Color color, float distance, bool countsDown = false)
    {
        _seen.Add(key);
        float d = countsDown ? -distance : distance;
        double now = anim.Now;
        if (!_states.TryGetValue(key, out var state))
        {
            state = new State();
            state.Set(value, now, fresh: true);
            _states[key] = state;
        }
        else if (state.Text != value)
        {
            state.Set(value, now, fresh: anim.Frozen);
        }

        float width = Measure(text, value, style);
        if (ds is null)
        {
            return width;
        }

        // Slot positions at rest, numbered from the end.
        int n = value.Length;
        float cursor = x;
        var slotX = new Dictionary<int, float>(n);
        for (int i = 0; i < n; i++)
        {
            slotX[n - 1 - i] = cursor;
            cursor += text.Width(value[i].ToString(), style);
        }

        foreach (var (id, slot) in state.Slots)
        {
            float sx = slotX.TryGetValue(id, out float px) ? px : slot.LastX;
            slot.LastX = sx;
            foreach (var (ch, start) in slot.Departing)
            {
                double e = anim.Frozen ? 1 : Curves.EaseInOut.Ease((now - start) / Duration);
                if (e >= 1)
                {
                    continue;
                }
                if (Record is { } record)
                {
                    char c0 = ch;
                    double s0 = start;
                    float x0 = sx;
                    record(dds =>
                    {
                        double ee = Curves.EaseInOut.Ease((anim.Now - s0) / Duration);
                        if (ee >= 1)
                        {
                            return false;
                        }
                        DrawChar(dds, text, c0, style, x0, y - d * (float)ee, color, 1 - ee, BlurRadius * (float)ee);
                        return true;
                    });
                }
                else
                {
                    Moving?.Invoke();
                    DrawChar(ds, text, ch, style, sx, y - d * (float)e, color, 1 - e, BlurRadius * (float)e);
                }
            }
            slot.Departing.RemoveAll(dep => anim.Frozen || now - dep.Start >= Duration);
            if (slot.Current is char current)
            {
                double e = anim.Frozen || double.IsNegativeInfinity(slot.ArriveStart)
                    ? 1
                    : Curves.EaseInOut.Ease((now - slot.ArriveStart) / Duration);
                if (e < 1 && Record is { } record)
                {
                    // Still arriving: drawn by the replay, at rest once it lands, until the next still image has it.
                    char c1 = current;
                    double s1 = slot.ArriveStart;
                    float x1 = sx;
                    record(dds =>
                    {
                        double ee = Curves.EaseInOut.Ease((anim.Now - s1) / Duration);
                        DrawChar(dds, text, c1, style, x1, y + d * (float)(1 - ee), color, ee, BlurRadius * (float)(1 - ee));
                        return ee < 1;
                    });
                    continue;
                }
                if (e < 1)
                {
                    Moving?.Invoke();
                }
                DrawChar(ds, text, current, style, sx, y + d * (float)(1 - e), color, e, BlurRadius * (float)(1 - e));
            }
        }
        state.Prune();
        return width;
    }

    private void DrawChar(CanvasDrawingSession ds, Text text, char c, TextStyle style, float x, float y, Color color,
        double opacity, float blur)
    {
        if (opacity <= 0.003)
        {
            return;
        }
        var layout = text.Layout(c.ToString(), style);
        if (blur < 0.08f)
        {
            ds.DrawTextLayout(layout, x, y, Theme.WithAlpha(color, opacity));
            return;
        }
        // The blurred glyph, in ten steps of blur, drawn once and reused: a roll costs a bitmap copy per character.
        int step = Math.Clamp((int)Math.Round(blur / BlurRadius * 10), 1, 10);
        var key = (c, style, color, step, ds.Dpi);
        if (!_blurred.TryGetValue(key, out var image))
        {
            if (_blurred.Count > 400)
            {
                foreach (var b in _blurred.Values)
                {
                    b.Dispose();
                }
                _blurred.Clear();
            }
            float sigma = BlurRadius * step / 10 * 0.5f;
            float pad = MathF.Ceiling(sigma * 3);
            var bounds = layout.LayoutBounds;
            image = new CanvasRenderTarget(ds, (float)bounds.Width + 2 * pad, (float)bounds.Height + 2 * pad, ds.Dpi);
            using (var list = new CanvasCommandList(ds))
            {
                using (var inner = list.CreateDrawingSession())
                {
                    inner.DrawTextLayout(layout, pad, pad, color);
                }
                using var effect = new GaussianBlurEffect { Source = list, BlurAmount = sigma, BorderMode = EffectBorderMode.Soft };
                using var s = image.CreateDrawingSession();
                s.Clear(Color.FromArgb(0, 0, 0, 0));
                s.DrawImage(effect);
            }
            _blurred[key] = image;
        }
        float padOut = MathF.Ceiling(BlurRadius * step / 10 * 0.5f * 3);
        ds.DrawImage(image, x - padOut, y - padOut, image.Bounds, (float)opacity);
    }

    private readonly Dictionary<(char, TextStyle, Color, int, float), CanvasRenderTarget> _blurred = [];

    private sealed class Slot
    {
        public char? Current;
        public double ArriveStart = double.NegativeInfinity;
        public readonly List<(char Char, double Start)> Departing = [];
        public float LastX;
    }

    private sealed class State
    {
        public string Text = "";
        public readonly Dictionary<int, Slot> Slots = [];

        public void Set(string value, double now, bool fresh)
        {
            int n = value.Length;
            var present = new HashSet<int>();
            for (int i = 0; i < n; i++)
            {
                int id = n - 1 - i;
                present.Add(id);
                char c = value[i];
                double start = now + i * Stagger;
                if (!Slots.TryGetValue(id, out var slot))
                {
                    slot = new Slot { Current = c, ArriveStart = fresh ? double.NegativeInfinity : start };
                    Slots[id] = slot;
                }
                else if (slot.Current != c)
                {
                    if (!fresh && slot.Current is char old)
                    {
                        slot.Departing.Add((old, start));
                    }
                    slot.Current = c;
                    slot.ArriveStart = fresh ? double.NegativeInfinity : start;
                }
            }
            int order = 0;
            foreach (var (id, slot) in Slots.OrderByDescending(kv => kv.Key))
            {
                if (!present.Contains(id) && slot.Current is char gone)
                {
                    if (!fresh)
                    {
                        slot.Departing.Add((gone, now + order * Stagger));
                    }
                    slot.Current = null;
                }
                order++;
            }
            Text = value;
        }

        public void Prune()
        {
            foreach (int id in Slots.Where(kv => kv.Value.Current is null && kv.Value.Departing.Count == 0).Select(kv => kv.Key).ToList())
            {
                Slots.Remove(id);
            }
        }
    }
}
