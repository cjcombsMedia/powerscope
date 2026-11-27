using System.Diagnostics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using PowerScope.Shell;
using Windows.Foundation;
using Windows.System;

namespace PowerScope.Card;

/// <summary>
/// The live card: a borderless, see-through, always-on-top window. Windows' own Acrylic material sits
/// behind the card's rounded shape (the Mac card's behind-window vibrancy), and the card is drawn over it.
/// Frames are drawn only while something moves; a still card costs nothing.
/// </summary>
internal sealed class CardWindow
{
    private readonly Window _window;
    private readonly Grid _root;
    private readonly SystemBackdropElement _acrylic;
    private readonly CanvasControl _canvas;
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private readonly Func<CardInputs> _inputs;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _clockTimer;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _hoverTimer;
    private CanvasRenderTarget? _cache;
    private bool _cacheValid;
    private bool _framesRunning;
    private double _lastFrame;
    private Hit? _pressed;
    private Point? _pointer;
    private float _cardHeight;
    // POWERSCOPE_PERF=1 logs how many frames of each kind were drawn every 10 s while the card is open.
    private static readonly bool s_perf = Environment.GetEnvironmentVariable("POWERSCOPE_PERF") == "1";
    private int _fullFrames, _staticFrames, _dynamicFrames;
    private double _perfSince;

    public CardWindow(Func<CardInputs> inputs)
    {
        _inputs = inputs;
        _window = new Window { SystemBackdrop = new TransparentBackdrop(), Title = CardScene.BrandName };
        _root = new Grid { Background = new SolidColorBrush(Colors.Transparent) };
        _acrylic = new SystemBackdropElement
        {
            CornerRadius = new CornerRadius(CardScene.CornerRadius),
            SystemBackdrop = new DesktopAcrylicBackdrop(),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
        };
        _canvas = new CanvasControl { ClearColor = Colors.Transparent, IsTabStop = true, UseSharedDevice = true };
        _root.Children.Add(_acrylic);
        _root.Children.Add(_canvas);
        _window.Content = _root;

        Scene = new CardScene(CanvasDevice.GetSharedDevice());
        _canvas.Draw += OnDraw;
        _canvas.PointerMoved += OnPointerMoved;
        _canvas.PointerPressed += OnPointerPressed;
        _canvas.PointerReleased += OnPointerReleased;
        _canvas.PointerExited += (_, _) =>
        {
            _pointer = null;
            SetHover(null);
        };
        _canvas.KeyDown += OnKeyDown;
        _window.Activated += (_, e) =>
        {
            if (e.WindowActivationState == WindowActivationState.Deactivated && IsVisible)
            {
                Deactivated?.Invoke();
            }
        };

        var presenter = _window.AppWindow.Presenter as OverlappedPresenter;
        presenter?.SetBorderAndTitleBar(false, false);
        if (presenter is not null)
        {
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
        }
        _window.AppWindow.IsShownInSwitchers = false;
        Hwnd = WinRT.Interop.WindowNative.GetWindowHandle(_window);
        Dwm.MakeFrameless(Hwnd);

        var queue = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        _clockTimer = queue.CreateTimer();
        _clockTimer.Interval = TimeSpan.FromSeconds(1);
        _clockTimer.Tick += (_, _) => Invalidate();
        _hoverTimer = queue.CreateTimer();
        _hoverTimer.Interval = TimeSpan.FromSeconds(0.8);
        _hoverTimer.IsRepeating = false;
        _hoverTimer.Tick += (_, _) => SetHover(_pointer);
    }

    public CardScene Scene { get; }
    public nint Hwnd { get; }
    public bool IsVisible { get; private set; }

    public event Action? Deactivated;
    public event Action<Hit>? Clicked;
    public event Action<string, double>? SliderMoved;
    public event Action? EscapePressed;
    public event Action? EnterPressed;

    public void SetTheme(bool dark)
    {
        Scene.Theme = dark ? Theme.Dark : Theme.Light;
        _root.RequestedTheme = dark ? ElementTheme.Dark : ElementTheme.Light;
        Invalidate();
    }

    /// <summary>Places the window (screen DIPs) with the card <paramref name="cardHeight"/> tall inside it.</summary>
    public void SetFrame(Rect frame, double scale, float cardHeight)
    {
        _cardHeight = cardHeight;
        _window.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(
            (int)Math.Round(frame.X * scale), (int)Math.Round(frame.Y * scale),
            (int)Math.Round(frame.Width * scale), (int)Math.Round(frame.Height * scale)));
        _acrylic.Margin = new Thickness(CardScene.InsetLeading, CardScene.InsetTop, CardScene.InsetTrailing,
            Math.Max(0, frame.Height - CardScene.InsetTop - cardHeight));
        _cacheValid = false;
        Invalidate();
    }

    public void Show()
    {
        IsVisible = true;
        Scene.Anim.Reset();
        Scene.Rolling.Reset();
        _cacheValid = false;
        _clock.Restart();
        _window.AppWindow.Show(activateWindow: true);
        Dwm.BringToTop(Hwnd);
        Native.SetForegroundWindow(Hwnd);
        _canvas.Focus(FocusState.Programmatic);
        Invalidate();
    }

    public void Hide()
    {
        IsVisible = false;
        StopFrames();
        _clockTimer.Stop();
        _hoverTimer.Stop();
        Scene.Hover = null;
        Scene.Dragging = null;
        _pressed = null;
        _window.AppWindow.Hide();
        _cache?.Dispose();
        _cache = null;
    }

    /// <summary>Something the card shows changed: draw a fresh frame.</summary>
    public void Invalidate()
    {
        if (!IsVisible)
        {
            return;
        }
        _cacheValid = false;
        _canvas.Invalidate();
    }

    // MARK: Frames

    private void StartFrames()
    {
        if (_framesRunning)
        {
            return;
        }
        _framesRunning = true;
        CompositionTarget.Rendering += OnRendering;
    }

    private void StopFrames()
    {
        if (!_framesRunning)
        {
            return;
        }
        _framesRunning = false;
        CompositionTarget.Rendering -= OnRendering;
    }

    private void OnRendering(object? sender, object e)
    {
        double now = _clock.Elapsed.TotalSeconds;
        // 60 frames a second while something lands, 45 (the Mac's flow rate) for the steady dots.
        double minimum = Scene.Anim.Busy ? 1.0 / 62 : 1.0 / 46;
        if (now - _lastFrame < minimum)
        {
            return;
        }
        _lastFrame = now;
        _canvas.Invalidate();
    }

    private void OnDraw(CanvasControl sender, CanvasDrawEventArgs args)
    {
        if (!IsVisible)
        {
            return;
        }
        var inputs = _inputs();
        double now = _clock.Elapsed.TotalSeconds;
        var ds = args.DrawingSession;
        bool useCache = _cacheValid && !Scene.Anim.Busy && Scene.Continuous;
        if (!useCache && Scene.Continuous && !Scene.Anim.Busy)
        {
            // Still parts once into the cache, then only the moving parts each frame.
            var size = sender.Size;
            if (_cache is null || _cache.Size != size)
            {
                _cache?.Dispose();
                _cache = new CanvasRenderTarget(sender, (float)size.Width, (float)size.Height);
            }
            using (var cs = _cache.CreateDrawingSession())
            {
                cs.Clear(Windows.UI.Color.FromArgb(0, 0, 0, 0));
                Scene.Draw(cs, inputs, now, ScenePass.Static);
            }
            _staticFrames++;
            _cacheValid = !Scene.Anim.Busy;
            useCache = true;
        }
        if (useCache && _cache is not null)
        {
            ds.DrawImage(_cache);
            Scene.Draw(ds, inputs, now, ScenePass.Dynamic);
            _dynamicFrames++;
        }
        else
        {
            Scene.Draw(ds, inputs, now);
            _fullFrames++;
        }
        if (s_perf && now - _perfSince >= 10)
        {
            Log.Write($"perf: {_fullFrames} full, {_staticFrames} cached-still, {_dynamicFrames} moving-only frames in {now - _perfSince:0} s");
            _fullFrames = _staticFrames = _dynamicFrames = 0;
            _perfSince = now;
        }

        if (Scene.Anim.Busy || Scene.Continuous)
        {
            StartFrames();
        }
        else
        {
            StopFrames();
        }
        if (Scene.NeedsClock)
        {
            _clockTimer.Start();
        }
        else
        {
            _clockTimer.Stop();
        }
    }

    // MARK: Input

    private void OnPointerMoved(object sender, PointerRoutedEventArgs e)
    {
        var p = e.GetCurrentPoint(_canvas).Position;
        _pointer = p;
        if (Scene.Dragging is string slider)
        {
            Drag(slider, p);
            return;
        }
        if (Scene.Hover is not null)
        {
            SetHover(null);
        }
        _hoverTimer.Stop();
        _hoverTimer.Start();
    }

    private void SetHover(Point? p)
    {
        if (Scene.Hover == p)
        {
            return;
        }
        Scene.Hover = p;
        Invalidate();
    }

    private void OnPointerPressed(object sender, PointerRoutedEventArgs e)
    {
        var point = e.GetCurrentPoint(_canvas);
        if (!point.Properties.IsLeftButtonPressed)
        {
            return;
        }
        SetHover(null);
        _hoverTimer.Stop();
        var p = point.Position;
        _pressed = Scene.Hits.LastOrDefault(h => h.Id != "tooltip" && h.Bounds.Contains(p));
        if (_pressed?.Id.StartsWith("slider-", StringComparison.Ordinal) == true)
        {
            Scene.Dragging = _pressed.Id["slider-".Length..];
            _canvas.CapturePointer(e.Pointer);
            Drag(Scene.Dragging, p);
        }
        e.Handled = true;
    }

    private void OnPointerReleased(object sender, PointerRoutedEventArgs e)
    {
        var p = e.GetCurrentPoint(_canvas).Position;
        if (Scene.Dragging is not null)
        {
            Scene.Dragging = null;
            _canvas.ReleasePointerCaptures();
            _pressed = null;
            Invalidate();
            return;
        }
        var pressed = _pressed;
        _pressed = null;
        if (pressed is not null && pressed.Bounds.Contains(p))
        {
            Clicked?.Invoke(pressed);
        }
    }

    private void Drag(string key, Point p)
    {
        if (!Scene.SliderTracks.TryGetValue(key, out var track))
        {
            return;
        }
        double f = Math.Clamp((p.X - track.X) / track.Width, 0, 1);
        double value = track.Min + f * (track.Max - track.Min);
        SliderMoved?.Invoke(key, Math.Round(value / 5) * 5);
    }

    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        switch (e.Key)
        {
            case VirtualKey.Escape:
                EscapePressed?.Invoke();
                e.Handled = true;
                break;
            case VirtualKey.Enter:
                EnterPressed?.Invoke();
                e.Handled = true;
                break;
        }
    }

    /// <summary>The card as the genie carries it: opaque background and its own shadow, at the screen's scale.</summary>
    public static CanvasRenderTarget Snapshot(CardInputs inputs, Theme theme, float width, float height, double scale)
    {
        var device = CanvasDevice.GetSharedDevice();
        var scene = new CardScene(device) { Theme = theme };
        scene.Anim.Frozen = true;
        var target = new CanvasRenderTarget(device, width, height, (float)(96 * scale));
        using var ds = target.CreateDrawingSession();
        ds.Clear(Windows.UI.Color.FromArgb(0, 0, 0, 0));
        scene.Draw(ds, inputs with { Snapshot = true }, 0);
        return target;
    }

    public float CardHeight => _cardHeight;
}
