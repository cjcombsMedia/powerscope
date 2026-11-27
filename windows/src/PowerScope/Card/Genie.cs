using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.UI.Composition;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using PowerScope.Core.Motion;
using PowerScope.Shell;
using Windows.Foundation;
using Microsoft.Graphics.DirectX;

namespace PowerScope.Card;

/// <summary>
/// Plays the open and close animations in a short-lived, see-through overlay window above the card, the
/// way the Mac app does: the card is rendered to an image, cut into ~1.5-point strips, and each strip gets
/// precomputed keyframes, so the whole effect runs in Windows' compositor with no per-frame app work.
/// The Spring style scales the whole card from 10% anchored on the icon, with a fade.
/// </summary>
internal sealed class GenieAnimator
{
    public const float TargetWidth = 22;
    public const float SpringMinScale = 0.1f;

    private Window? _window;
    private Grid? _root;
    private ContainerVisual? _container;
    private CompositionGraphicsDevice? _graphics;
    private int _generation;
    private readonly List<CompositionDrawingSurface> _surfaces = [];

    /// <summary>Drops any animation in flight without calling its handoff or completion (used before sleep).</summary>
    public void Cancel()
    {
        _generation++;
        Clear();
        _window?.AppWindow.Hide();
    }

    /// <summary>
    /// The genie. Rectangles are in screen DIPs. <paramref name="handoff"/> swaps in the real card (after
    /// opening, before closing); <paramref name="completion"/> runs when the overlay has gone.
    /// </summary>
    public void Run(CanvasRenderTarget image, Rect panel, float contentFarInset, Point target, bool targetBelow, bool opening,
        double duration, double scale, Action handoff, Action completion)
    {
        var (overlay, container) = Prepare(panel, target, scale);
        int token = _generation;
        var compositor = container.Compositor;
        var local = new RectD(panel.X - overlay.X, panel.Y - overlay.Y, panel.Width, panel.Height);
        double far = targetBelow ? local.Top + contentFarInset : local.Bottom - contentFarInset;
        var geometry = new GenieGeometry(local, far, target.X - overlay.X, target.Y - overlay.Y, TargetWidth, overlay.Height, targetBelow);

        var strips = MakeStrips(image, local, scale, container);
        double start = opening ? 1 : 0;
        foreach (var (visual, top, bottom) in strips)
        {
            Place(visual, geometry.Frame(top, bottom, start));
        }
        container.Opacity = (float)GenieGeometry.Opacity(start);
        ShowOverlay();

        if (!opening)
        {
            // Let the overlay (identical to the card at this instant) reach the screen before the card leaves.
            After(0.03, () =>
            {
                if (token == _generation)
                {
                    handoff();
                }
            });
        }

        const int steps = 48;
        var progress = Enumerable.Range(0, steps + 1).Select(k =>
        {
            double u = (double)k / steps;
            // Opening flows out of the icon immediately and settles; closing eases in and out like minimize.
            return opening ? Math.Pow(1 - u, 3) : Curves.CubicInOut(u);
        }).ToArray();

        var linear = compositor.CreateLinearEasingFunction();
        var batch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        foreach (var (visual, top, bottom) in strips)
        {
            var offset = compositor.CreateVector3KeyFrameAnimation();
            var size = compositor.CreateVector2KeyFrameAnimation();
            for (int k = 0; k <= steps; k++)
            {
                var f = geometry.Frame(top, bottom, progress[k]);
                float t = (float)k / steps;
                offset.InsertKeyFrame(t, new Vector3((float)f.X, (float)f.Y, 0), linear);
                size.InsertKeyFrame(t, new Vector2((float)f.Width, (float)f.Height), linear);
            }
            offset.Duration = size.Duration = TimeSpan.FromSeconds(duration);
            visual.StartAnimation("Offset", offset);
            visual.StartAnimation("Size", size);
        }
        var fade = compositor.CreateScalarKeyFrameAnimation();
        for (int k = 0; k <= steps; k++)
        {
            fade.InsertKeyFrame((float)k / steps, (float)GenieGeometry.Opacity(progress[k]), linear);
        }
        fade.Duration = TimeSpan.FromSeconds(duration);
        container.StartAnimation("Opacity", fade);
        batch.End();
        batch.Completed += (_, _) => Finish(token, opening, handoff, completion);
    }

    /// <summary>The fallback: the whole card scales from 10% anchored on the icon, with a spring, and fades in.</summary>
    public void RunSpring(CanvasRenderTarget image, Rect panel, Point target, bool opening, double slowMotion, double scale,
        Action handoff, Action completion)
    {
        var (overlay, container) = Prepare(panel, target, scale);
        int token = _generation;
        var compositor = container.Compositor;
        var card = compositor.CreateSpriteVisual();
        card.Size = new Vector2((float)panel.Width, (float)panel.Height);
        card.Offset = new Vector3((float)(panel.X - overlay.X), (float)(panel.Y - overlay.Y), 0);
        card.CenterPoint = new Vector3((float)(target.X - panel.X), (float)(target.Y - panel.Y), 0);
        card.Brush = compositor.CreateSurfaceBrush(Surface(image, new Rect(0, 0, image.SizeInPixels.Width, image.SizeInPixels.Height)));
        container.Children.InsertAtTop(card);
        float small = SpringMinScale;
        card.Scale = opening ? new Vector3(small, small, 1) : Vector3.One;
        card.Opacity = opening ? 0 : 1;
        ShowOverlay();
        if (!opening)
        {
            After(0.03, () =>
            {
                if (token == _generation)
                {
                    handoff();
                }
            });
        }

        var batch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        var scaleAnim = compositor.CreateVector3KeyFrameAnimation();
        var fade = compositor.CreateScalarKeyFrameAnimation();
        var linear = compositor.CreateLinearEasingFunction();
        if (opening)
        {
            // CASpringAnimation(mass 1, stiffness 300, damping 22), baked into keyframes.
            var spring = Spring.CoreAnimation(300, 22);
            double seconds = spring.SettlingDuration;
            const int steps = 60;
            for (int k = 0; k <= steps; k++)
            {
                double t = seconds * k / steps;
                float s = (float)(small + (1 - small) * spring.Value(t));
                scaleAnim.InsertKeyFrame((float)k / steps, new Vector3(s, s, 1), linear);
            }
            scaleAnim.Duration = TimeSpan.FromSeconds(seconds * slowMotion);
            fade.InsertKeyFrame(0, 0);
            fade.InsertKeyFrame(1, 1, linear);
            fade.Duration = TimeSpan.FromSeconds(0.16 * slowMotion);
        }
        else
        {
            var curve = compositor.CreateCubicBezierEasingFunction(new Vector2(0.5f, 0), new Vector2(0.9f, 0.6f));
            scaleAnim.InsertKeyFrame(0, Vector3.One);
            scaleAnim.InsertKeyFrame(1, new Vector3(small, small, 1), curve);
            scaleAnim.Duration = TimeSpan.FromSeconds(0.24 * slowMotion);
            var easeIn = compositor.CreateCubicBezierEasingFunction(new Vector2(0.42f, 0), new Vector2(1, 1));
            fade.InsertKeyFrame(0, 1);
            fade.InsertKeyFrame(1, 0, easeIn);
            fade.Duration = scaleAnim.Duration;
        }
        card.StartAnimation("Scale", scaleAnim);
        card.StartAnimation("Opacity", fade);
        batch.End();
        batch.Completed += (_, _) => Finish(token, opening, handoff, completion);
    }

    // MARK: Shared

    private (Rect Overlay, ContainerVisual Container) Prepare(Rect panel, Point target, double scale)
    {
        _generation++;
        EnsureWindow();
        Clear();
        float pad = TargetWidth;
        var overlay = Union(panel, new Rect(target.X - pad, target.Y - 2, pad * 2, 4));
        overlay = new Rect(Math.Floor(overlay.X - 2), Math.Floor(overlay.Y - 2), Math.Ceiling(overlay.Width + 4), Math.Ceiling(overlay.Height + 4));
        _window!.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(
            (int)Math.Round(overlay.X * scale), (int)Math.Round(overlay.Y * scale),
            (int)Math.Round(overlay.Width * scale), (int)Math.Round(overlay.Height * scale)));
        return (overlay, _container!);
    }

    private void ShowOverlay()
    {
        var aw = _window!.AppWindow;
        aw.Show(activateWindow: false);
        Dwm.BringToTop(Microsoft.UI.Win32Interop.GetWindowFromWindowId(aw.Id));
    }

    private void Finish(int token, bool opening, Action handoff, Action completion)
    {
        if (token != _generation)
        {
            return;
        }
        if (opening)
        {
            handoff();
            After(0.05, () =>
            {
                if (token == _generation)
                {
                    _window?.AppWindow.Hide();
                    Clear();
                }
                completion();
            });
        }
        else
        {
            _window?.AppWindow.Hide();
            Clear();
            completion();
        }
    }

    private List<(SpriteVisual Visual, double Top, double Bottom)> MakeStrips(CanvasRenderTarget image, RectD panel, double scale,
        ContainerVisual container)
    {
        var compositor = container.Compositor;
        int pixelsHigh = (int)image.SizeInPixels.Height;
        int pixelsWide = (int)image.SizeInPixels.Width;
        int count = Math.Clamp((int)(panel.Height / 1.5), 16, 300);
        var strips = new List<(SpriteVisual, double, double)>(count);
        for (int i = 0; i < count; i++)
        {
            int r0 = (int)Math.Round((double)i * pixelsHigh / count);
            int r1 = (int)Math.Round((double)(i + 1) * pixelsHigh / count);
            if (r1 <= r0)
            {
                continue;
            }
            var visual = compositor.CreateSpriteVisual();
            var brush = compositor.CreateSurfaceBrush(Surface(image, new Rect(0, r0, pixelsWide, r1 - r0)));
            brush.Stretch = CompositionStretch.Fill;
            brush.BitmapInterpolationMode = CompositionBitmapInterpolationMode.Linear;
            visual.Brush = brush;
            container.Children.InsertAtTop(visual);
            double top = panel.Top + (double)r0 / pixelsHigh * panel.Height;
            double bottom = panel.Top + (double)r1 / pixelsHigh * panel.Height;
            strips.Add((visual, top, bottom));
        }
        return strips;
    }

    /// <summary>A composition surface holding one region of the snapshot, in pixels.</summary>
    private CompositionDrawingSurface Surface(CanvasRenderTarget image, Rect source)
    {
        var surface = _graphics!.CreateDrawingSurface(new Size(source.Width, source.Height), DirectXPixelFormat.B8G8R8A8UIntNormalized,
            DirectXAlphaMode.Premultiplied);
        using (var ds = CanvasComposition.CreateDrawingSession(surface))
        {
            ds.Clear(Windows.UI.Color.FromArgb(0, 0, 0, 0));
            // The session works in DIPs at 96 dpi here, so pixels are DIPs; the image is drawn pixel for pixel.
            var dips = new Rect(source.X * 96 / image.Dpi, source.Y * 96 / image.Dpi, source.Width * 96 / image.Dpi, source.Height * 96 / image.Dpi);
            ds.DrawImage(image, new Rect(0, 0, source.Width, source.Height), dips);
        }
        _surfaces.Add(surface);
        return surface;
    }

    private static void Place(SpriteVisual visual, RectD f)
    {
        visual.Offset = new Vector3((float)f.X, (float)f.Y, 0);
        visual.Size = new Vector2((float)f.Width, (float)f.Height);
    }

    private void Clear()
    {
        _container?.Children.RemoveAll();
        foreach (var s in _surfaces)
        {
            s.Dispose();
        }
        _surfaces.Clear();
    }

    private void EnsureWindow()
    {
        if (_window is not null)
        {
            return;
        }
        var window = new Window { SystemBackdrop = new TransparentBackdrop(), Title = "CJ's PowerScope animation" };
        var root = new Grid { Background = new SolidColorBrush(Colors.Transparent), IsHitTestVisible = false };
        window.Content = root;
        if (window.AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.SetBorderAndTitleBar(false, false);
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
        }
        window.AppWindow.IsShownInSwitchers = false;
        nint hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
        Dwm.MakeFrameless(hwnd, clickThrough: true);
        var compositor = ElementCompositionPreview.GetElementVisual(root).Compositor;
        _container = compositor.CreateContainerVisual();
        ElementCompositionPreview.SetElementChildVisual(root, _container);
        _graphics = CanvasComposition.CreateCompositionGraphicsDevice(compositor, CanvasDevice.GetSharedDevice());
        _window = window;
        _root = root;
    }

    private static Rect Union(Rect a, Rect b)
    {
        double left = Math.Min(a.Left, b.Left), top = Math.Min(a.Top, b.Top);
        return new Rect(left, top, Math.Max(a.Right, b.Right) - left, Math.Max(a.Bottom, b.Bottom) - top);
    }

    private static readonly HashSet<Microsoft.UI.Dispatching.DispatcherQueueTimer> s_pending = [];

    /// <summary>Runs <paramref name="action"/> once after a delay on the UI thread.</summary>
    public static void After(double seconds, Action action)
    {
        var queue = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        var timer = queue.CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(seconds);
        timer.IsRepeating = false;
        timer.Tick += (t, _) =>
        {
            s_pending.Remove(t);
            action();
        };
        s_pending.Add(timer);
        timer.Start();
    }
}
