using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Brushes;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Geometry;
using PowerScope.Core.Model;
using Windows.Foundation;
using Windows.UI;

namespace PowerScope.Card;

internal enum ScenePass
{
    /// <summary>Everything.</summary>
    All,
    /// <summary>Everything that isn't moving on its own.</summary>
    Static,
    /// <summary>Only the parts that move every frame.</summary>
    Dynamic,
}

/// <summary>One app in "Using the most energy", with its icon.</summary>
internal sealed record AppEnergy(string Key, string Name, double Watts, CanvasBitmap? Icon);

internal enum AnimationStyle
{
    Genie,
    Spring,
}

/// <summary>Everything the card shows. Built fresh for each frame from the monitor, the settings and the panel.</summary>
internal sealed record CardInputs
{
    public PowerSnapshot Reading { get; init; } = PowerSnapshot.Empty;
    public IReadOnlyList<PowerSample> History { get; init; } = [];
    public int SampleCount { get; init; }
    public double PollInterval { get; init; } = 2;
    public ChargeColors Colors { get; init; } = ChargeColors.Standard;
    public bool ShowPercentage { get; init; } = true;
    public AnimationStyle Animation { get; init; } = AnimationStyle.Genie;
    public bool LaunchAtLogin { get; init; }
    public bool HideWindowsBattery { get; init; }
    public bool ExplorerRestartPending { get; init; }
    public string? TaskbarError { get; init; }
    public string? LoginError { get; init; }
    public IReadOnlyList<AppEnergy> TopApps { get; init; } = [];
    public double? AppsWatts { get; init; }
    public bool ShowSettings { get; init; }
    /// <summary>False while the card is still flying out; the ring fills once it lands.</summary>
    public bool Revealed { get; init; } = true;
    /// <summary>Drawn for the genie: an opaque background and its own shadow instead of live Acrylic.</summary>
    public bool Snapshot { get; init; }
    public string Version { get; init; } = "";
    public DateTimeOffset Now { get; init; } = DateTimeOffset.Now;
}

/// <summary>Something on the card that takes a click.</summary>
internal sealed record Hit(Rect Bounds, string Id, string? Tooltip = null, double Value = 0);

/// <summary>
/// The card, drawn the way the Mac's CardView lays it out: 360 points wide, 20-point corners, 16 points of
/// padding and a 10-point gap between sections, with transparent room around it for the shadow. One code
/// path measures and draws, so the window is always exactly the height of what's drawn.
/// </summary>
internal sealed partial class CardScene
{
    public const float Width = 360;
    public const float CornerRadius = 20;
    public const float InsetTop = 10, InsetLeading = 22, InsetBottom = 30, InsetTrailing = 22;
    public const float WindowWidth = Width + InsetLeading + InsetTrailing;
    private const float Padding = 16;
    private const float Spacing = 10;
    private const float ContentWidth = Width - 2 * Padding;

    private readonly Text _text;
    private readonly Icons _icons;
    private readonly ICanvasResourceCreator _device;
    private readonly FlowPhases _phases = new();

    public CardScene(ICanvasResourceCreator device)
    {
        _device = device;
        _text = new Text(device);
        _icons = new Icons(device);
    }

    public Animator Anim { get; } = new();
    public RollingText Rolling { get; } = new();
    public List<Hit> Hits { get; } = [];
    public Theme Theme { get; set; } = Theme.Dark;

    /// <summary>Set by the frame loop: true while something moves every frame (flow dots, the charging spark, the pulse).</summary>
    public bool Continuous { get; private set; }

    /// <summary>Set by the frame loop: something changes once a second (the "Updated … ago" pill).</summary>
    public bool NeedsClock { get; private set; }

    /// <summary>Which slider is being dragged, if any.</summary>
    public string? Dragging { get; set; }

    /// <summary>The pointer, for hover tooltips.</summary>
    public Point? Hover { get; set; }

    // Per-frame state
    /// <summary>Where static parts draw: null when measuring, or in a dynamic-only pass.</summary>
    private CanvasDrawingSession? _ds;
    /// <summary>The session of an all-in-one pass, where moving parts draw straight away.</summary>
    private CanvasDrawingSession? _dyn;
    private ScenePass _pass;
    private double _settingsFade;
    /// <summary>
    /// The moving parts (flow dots, the charging spark, the LIVE pulse), recorded during a static pass with
    /// their positions, and replayed each frame over the cached still image with no layout work at all.
    /// Each returns whether it's still moving.
    /// </summary>
    private readonly List<Func<CanvasDrawingSession, bool>> _ops = [];
    private CardInputs _in = new();
    private PowerSnapshot R => _in.Reading;

    /// <summary>The window height for these inputs (card plus shadow room).</summary>
    public float Measure(CardInputs inputs)
    {
        _in = inputs;
        _ds = null;
        Hits.Clear();
        return InsetTop + CardHeight() + InsetBottom;
    }

    /// <summary>
    /// Draws a frame with the window's top-left corner at the origin. While only the flow dots, the spark
    /// or the pulse move, the card draws its still parts once into a cached bitmap (<see cref="ScenePass.Static"/>)
    /// and then only the moving parts over it each frame (<see cref="ScenePass.Dynamic"/>).
    /// </summary>
    public void Draw(CanvasDrawingSession ds, CardInputs inputs, double now, ScenePass pass = ScenePass.All)
    {
        if (pass == ScenePass.Dynamic)
        {
            DrawDynamic(ds, now);
            return;
        }
        _in = inputs;
        _pass = pass;
        _ops.Clear();
        Rolling.Record = pass == ScenePass.Static ? op => _ops.Add(op) : null;
        Rolling.Moving = () => Continuous = true;
        _ds = ds;
        _dyn = pass == ScenePass.All ? ds : null;
        Hits.Clear();
        Continuous = false;
        NeedsClock = false;
        Anim.Now = now;
        Anim.BeginFrame();
        Rolling.BeginFrame();

        float height = CardHeight();
        var card = new Rect(InsetLeading, InsetTop, Width, height);
        if (_ds is not null)
        {
            DrawBackground(card);
        }
        float x = InsetLeading + Padding, y = InsetTop + Padding;

        // The dashboard always sets the card's size; settings fade in over it (opacity and a 6-point rise).
        double settings = Anim.Value("settings", inputs.ShowSettings ? 1 : 0, Motion.EaseInOut(0.25));
        _settingsFade = settings;
        // Layers cost an offscreen surface each, so they're used only while the pages crossfade.
        if (settings <= 0)
        {
            Dashboard(x, y, interactive: !inputs.ShowSettings);
        }
        else if (settings >= 1)
        {
            Settings(x, y, height - 2 * Padding, interactive: inputs.ShowSettings);
        }
        else
        {
            using (ds.CreateLayer((float)(1 - settings)))
            {
                Dashboard(x, y, interactive: !inputs.ShowSettings);
            }
            using (ds.CreateLayer((float)settings))
            {
                Settings(x, y + (float)(1 - settings) * 6, height - 2 * Padding, interactive: inputs.ShowSettings);
            }
        }
        DrawTooltip();

        _ds = null;
        _dyn = null;
        Anim.EndFrame();
        Rolling.EndFrame();
    }

    private float CardHeight()
    {
        var ds = _ds;
        var dyn = _dyn;
        _ds = null;
        _dyn = null;
        var hits = Hits.ToList();
        float dashboard = Dashboard(0, 0, interactive: false);
        // The settings page only matters while it's showing or fading.
        float settings = _in.ShowSettings || _settingsFade > 0 ? Settings(0, 0, 0, interactive: false) : 0;
        Hits.Clear();
        Hits.AddRange(hits);
        _ds = ds;
        _dyn = dyn;
        return Math.Max(dashboard, settings) + 2 * Padding;
    }

    /// <summary>Replays the recorded moving parts at <paramref name="now"/>. Sets <see cref="Continuous"/>.</summary>
    private void DrawDynamic(CanvasDrawingSession ds, double now)
    {
        Anim.Now = now;
        bool moving = false;
        foreach (var op in _ops)
        {
            moving |= op(ds);
        }
        Continuous = moving;
    }

    /// <summary>Something that moves every frame: drawn now in a full pass, recorded in a static pass.</summary>
    private void Moving(Func<CanvasDrawingSession, bool> op)
    {
        if (_dyn is { } ds)
        {
            Continuous |= op(ds);
        }
        else if (_ds is not null && _pass == ScenePass.Static)
        {
            _ops.Add(op);
            Continuous = true;
        }
    }

    private Color LevelColor => Theme.Level(_in.Colors.Level(R.ChargePercent ?? 100));

    private float Dashboard(float x, float y, bool interactive)
    {
        float top = y;
        y += Header(x, y, interactive) + Spacing;
        y += Hero(x, y) + Spacing;
        y += Flow(x, y) + Spacing;
        y += Tiles(x, y) + Spacing;
        y += ConnectionBadge(x, y) + Spacing;
        y += HealthStrip(x, y) + Spacing;
        y += Sparkline(x, y) + Spacing;
        y += TopUsers(x, y);
        return y - top;
    }

    // MARK: Background

    private void DrawBackground(Rect card)
    {
        // Drawn once per size, charge color and appearance; a frame only copies the bitmap.
        var level = LevelColor;
        string key = string.Create(System.Globalization.CultureInfo.InvariantCulture,
            $"{card.Height:0.0}|{level}|{Theme.IsDark}|{_in.Snapshot}");
        var bounds = new Rect(0, 0, WindowWidth, card.Bottom + InsetBottom);
        Cached(_ds!, "background", key, bounds, ds => DrawBackgroundNow(ds, card));
    }

    private readonly Dictionary<string, (string Key, CanvasRenderTarget Image)> _bitmaps = [];

    /// <summary>
    /// Draws <paramref name="draw"/> (in window coordinates) into a bitmap the first time, and copies the
    /// bitmap after that until <paramref name="key"/> changes. Each slot holds one bitmap.
    /// </summary>
    private void Cached(CanvasDrawingSession ds, string slot, string key, Rect bounds, Action<CanvasDrawingSession> draw)
    {
        string fullKey = key + "|" + ds.Dpi.ToString(System.Globalization.CultureInfo.InvariantCulture);
        if (!_bitmaps.TryGetValue(slot, out var entry) || entry.Key != fullKey)
        {
            var size = new Windows.Foundation.Size(Math.Ceiling(bounds.Width), Math.Ceiling(bounds.Height));
            var image = entry.Image is { } old && old.Size == size && old.Dpi == ds.Dpi
                ? old
                : new CanvasRenderTarget(ds, (float)size.Width, (float)size.Height, ds.Dpi);
            if (!ReferenceEquals(image, entry.Image))
            {
                entry.Image?.Dispose();
            }
            using (var s = image.CreateDrawingSession())
            {
                s.Clear(Windows.UI.Color.FromArgb(0, 0, 0, 0));
                s.Transform = Matrix3x2.CreateTranslation((float)-bounds.X, (float)-bounds.Y);
                draw(s);
            }
            entry = (fullKey, image);
            _bitmaps[slot] = entry;
        }
        ds.DrawImage(entry.Image, (float)bounds.X, (float)bounds.Y);
    }

    private void DrawBackgroundNow(CanvasDrawingSession ds, Rect card)
    {
        bool dark = Theme.IsDark;
        var shape = CanvasGeometry.CreateRoundedRectangle(ds, card, CornerRadius, CornerRadius);
        if (_in.Snapshot)
        {
            // The opaque card the genie carries, with its own shadow (black 45% / 18%, radius 14, 7 down).
            using (var list = new CanvasCommandList(ds))
            {
                using (var s = list.CreateDrawingSession())
                {
                    s.FillGeometry(shape, Theme.Grey(0));
                }
                using var shadow = new ShadowEffect { Source = list, BlurAmount = 7, ShadowColor = Theme.Grey(0, dark ? 0.45 : 0.18) };
                ds.DrawImage(shadow, new Vector2(0, 7));
            }
            ds.FillGeometry(shape, dark ? Theme.Grey(0.16, 0.97) : Theme.Grey(0.955, 0.97));
        }
        else
        {
            // The live card sits on Acrylic: only its shadow is drawn here, outside the card's shape.
            DrawLiveShadow(ds, card, shape, dark);
        }

        // A faint wash of the charge color from behind the gauge.
        var level = LevelColor;
        using (var wash = new CanvasRadialGradientBrush(ds, Theme.WithAlpha(level, dark ? 0.16 : 0.08), Theme.WithAlpha(level, 0)))
        {
            wash.Center = new Vector2((float)(card.X + card.Width * 0.2), (float)(card.Y + card.Height * 0.17));
            wash.RadiusX = wash.RadiusY = 250;
            ds.FillGeometry(shape, wash);
        }
        var border = CanvasGeometry.CreateRoundedRectangle(ds, Inset(card, 0.25f), CornerRadius - 0.25f, CornerRadius - 0.25f);
        ds.DrawGeometry(border, Theme.Ink_(dark ? 0.14 : 0.08), 0.5f);
    }

    private void DrawLiveShadow(CanvasDrawingSession ds, Rect card, CanvasGeometry shape, bool dark)
    {
        using var list = new CanvasCommandList(ds);
        using (var s = list.CreateDrawingSession())
        {
            s.FillGeometry(shape, Theme.Grey(0));
        }
        using var shadow = new ShadowEffect { Source = list, BlurAmount = 7, ShadowColor = Theme.Grey(0, dark ? 0.45 : 0.22) };
        var outside = CanvasGeometry.CreateRectangle(ds, -50, -50, (float)card.Right + 100, (float)card.Bottom + 100)
            .CombineWith(shape, Matrix3x2.Identity, CanvasGeometryCombine.Exclude);
        using (ds.CreateLayer(1, outside))
        {
            ds.DrawImage(shadow, new Vector2(0, 7));
        }
    }

    // MARK: Shared drawing

    private static Rect Inset(Rect r, float by) => new(r.X + by, r.Y + by, Math.Max(0, r.Width - 2 * by), Math.Max(0, r.Height - 2 * by));

    /// <summary>The Mac's tileBackground: primary at 4.5%, a 0.5-point hairline at 6%.</summary>
    private void TileBackground(Rect r, float radius = 12)
    {
        if (_ds is not { } ds)
        {
            return;
        }
        ds.FillRoundedRectangle(r, radius, radius, Theme.Ink_(0.045));
        ds.DrawRoundedRectangle(Inset(r, 0.25f), radius - 0.25f, radius - 0.25f, Theme.Ink_(0.06), 0.5f);
    }

    private void Capsule(Rect r, Color color)
    {
        float radius = (float)Math.Min(r.Width, r.Height) / 2;
        _ds?.FillRoundedRectangle(r, radius, radius, color);
    }

    private void Symbol(Icon icon, float cx, float cy, float size, Color color, bool gradient = false)
    {
        if (gradient)
        {
            var (top, bottom) = Theme.Gradient(color);
            _icons.Draw(_ds, icon, cx, cy, size, top, bottom);
        }
        else
        {
            _icons.Draw(_ds, icon, cx, cy, size, color);
        }
    }

    /// <summary>A tile's caption-style header: symbol, then the title in small caps tracking (MetricTile, HealthStrip).</summary>
    private float TileHeader(float x, float y, Icon icon, Color tint, string title, bool centered = false, float width = 0)
    {
        var style = new TextStyle(9, Weight.Semibold, 0.5f);
        string upper = title.ToUpperInvariant();
        float iconW = Icons.Width(icon, 9.5f);
        float total = iconW + 4 + _text.Width(upper, style);
        float left = centered ? x + (width - total) / 2 : x;
        float h = Text.LineHeight(style);
        Symbol(icon, left + iconW / 2, y + h / 2, 9.5f, tint, gradient: true);
        _text.Draw(_ds, upper, style, left + iconW + 4, y, Theme.Secondary);
        return h;
    }

    private void Tooltip(Rect bounds, string text) => Hits.Add(new Hit(bounds, "tooltip", text));

    private void DrawTooltip()
    {
        if (_ds is not { } ds || Hover is not Point p || Dragging is not null)
        {
            return;
        }
        var hit = Hits.LastOrDefault(h => h.Tooltip is not null && h.Bounds.Contains(p));
        if (hit?.Tooltip is not string tip)
        {
            return;
        }
        var style = new TextStyle(11);
        const float maxW = 240;
        float w = Math.Min(maxW, _text.Width(tip, style) + 1);
        float h = _text.Height(tip, style, w);
        float x = (float)Math.Clamp(p.X + 8, InsetLeading + 4, InsetLeading + Width - w - 20);
        float y = (float)p.Y + 20;
        var box = new Rect(x, y, w + 16, h + 10);
        ds.FillRoundedRectangle(box, 5, 5, Theme.IsDark ? Theme.Grey(0.2, 0.98) : Theme.Grey(0.98, 0.98));
        ds.DrawRoundedRectangle(box, 5, 5, Theme.Ink_(0.15), 0.5f);
        _text.DrawWrapped(ds, tip, style, x + 8, y + 5, w, Theme.Primary);
    }

    /// <summary>Text centered in a box, one line.</summary>
    private void CenteredText(string text, TextStyle style, float cx, float y, Color color)
    {
        float w = _text.Width(text, style);
        _text.Draw(_ds, text, style, cx - w / 2, y, color);
    }

    /// <summary>A crossfaded line of text (SwiftUI's contentTransition(.opacity) under numberChange).</summary>
    private void FadedText(string key, string text, TextStyle style, float x, float y, Color color, float wrapWidth = 0)
    {
        foreach (var (value, opacity) in Anim.CrossFade(key, text, 0.3))
        {
            var c = Theme.WithAlpha(color, opacity);
            if (wrapWidth > 0)
            {
                _text.DrawWrapped(_ds, value, style, x, y, wrapWidth, c);
            }
            else
            {
                _text.Draw(_ds, value, style, x, y, c);
            }
        }
    }
}
