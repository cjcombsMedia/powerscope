using PowerScope.Shell;
using Windows.Foundation;

namespace PowerScope.Card;

/// <summary>
/// Owns the pop-out, the Mac's PanelController: placement next to the tray icon, the genie (or spring) in
/// and out, and dismissal on Escape or a click elsewhere. On a taskbar at the bottom of the screen the card
/// stands on the taskbar and pours up out of the icon; on a taskbar at the top it hangs below it, as on the Mac.
/// </summary>
internal sealed class PanelController
{
    private readonly CardWindow _card;
    private readonly GenieAnimator _genie = new();
    private readonly Func<CardInputs> _inputs;
    private readonly Func<Native.RECT?> _iconRect;
    private readonly Func<AnimationStyle> _style;

    private bool _wantsShown;
    private bool _onScreen;
    private bool _animating;
    private bool _slowMotion;
    private bool _revealed = true;
    private DateTime _outsideDismissAt = DateTime.MinValue;
    private Placement _placement;
    private float _contentHeight;

    public PanelController(CardWindow card, Func<CardInputs> inputs, Func<Native.RECT?> iconRect, Func<AnimationStyle> style)
    {
        _card = card;
        _inputs = inputs;
        _iconRect = iconRect;
        _style = style;
        _card.Deactivated += () =>
        {
            if (_wantsShown && !_animating)
            {
                _outsideDismissAt = DateTime.Now;
                Hide();
            }
        };
        _card.EscapePressed += () => Hide();
    }

    public bool IsShown => _wantsShown;
    public bool ShowSettings { get; set; }
    /// <summary>False while the card is still flying out; the ring fills once it lands.</summary>
    public bool Revealed => _revealed;

    /// <summary>Tells PowerCoordinator when the card is wanted on screen or not, with a reason for the log.</summary>
    public event Action<bool, string>? VisibilityChanged;

    public void Toggle(bool slow = false)
    {
        // If clicking the icon already closed the card (it lost focus to the taskbar), this click belongs
        // to that same gesture; don't reopen.
        if (!_wantsShown && (DateTime.Now - _outsideDismissAt).TotalSeconds < 0.5)
        {
            return;
        }
        if (_wantsShown)
        {
            Hide(slow);
        }
        else
        {
            Show(slow);
        }
    }

    public void Show(bool slow = false, bool settingsPage = false)
    {
        if (settingsPage)
        {
            ShowSettings = true;
            _card.Invalidate();
        }
        bool was = _wantsShown;
        _wantsShown = true;
        _slowMotion = slow;
        if (!was)
        {
            VisibilityChanged?.Invoke(true, "card opened");
        }
        Reconcile();
    }

    public void Hide(bool slow = false)
    {
        bool was = _wantsShown;
        _wantsShown = false;
        _slowMotion = slow;
        // Snapshot the card for the genie before PowerCoordinator stops the energy meter (which empties
        // the app list), so the card leaves looking exactly as it was.
        Reconcile();
        if (was)
        {
            VisibilityChanged?.Invoke(false, "card closed");
        }
    }

    /// <summary>Closes at once, with no animation: the card's frame loop stops right away. Before sleep and when the screens go off.</summary>
    public void CloseNow(string reason)
    {
        if (!_wantsShown && !_onScreen && !_animating)
        {
            return;
        }
        bool was = _wantsShown;
        _genie.Cancel();
        _wantsShown = false;
        _onScreen = false;
        _animating = false;
        _slowMotion = false;
        _card.Hide();
        ShowSettings = false;
        if (was)
        {
            VisibilityChanged?.Invoke(false, reason);
        }
    }

    private void Reconcile()
    {
        if (_animating || _wantsShown == _onScreen)
        {
            return;
        }
        if (_wantsShown)
        {
            Present();
        }
        else
        {
            Dismiss();
        }
    }

    // MARK: Present / dismiss

    private void Present()
    {
        _onScreen = true;
        _animating = true;
        _revealed = false;
        _placement = Place();
        var p = _placement;
        _card.SetFrame(p.Frame, p.Scale, _contentHeight);

        using var image = CardWindow.Snapshot(_inputs(), _card.Scene.Theme, (float)p.Frame.Width, (float)p.Frame.Height, p.Scale);
        Animate(image, p, opening: true,
            handoff: () =>
            {
                _card.Show();
                // The gauge fills once the card has landed.
                _revealed = true;
                _card.Invalidate();
            },
            completion: FinishAnimation);
    }

    private void Dismiss()
    {
        _onScreen = false;
        _animating = true;
        var p = _placement;
        using var image = CardWindow.Snapshot(_inputs(), _card.Scene.Theme, (float)p.Frame.Width, (float)p.Frame.Height, p.Scale);
        Animate(image, p, opening: false, handoff: _card.Hide, completion: FinishAnimation);
    }

    private void Animate(Microsoft.Graphics.Canvas.CanvasRenderTarget image, Placement p, bool opening, Action handoff, Action completion)
    {
        if (_style() == AnimationStyle.Genie)
        {
            double duration = (opening ? 0.38 : 0.34) * (_slowMotion ? 5 : 1);
            float far = p.TargetBelow ? CardScene.InsetTop : CardScene.InsetBottom - p.ClippedBottom;
            _genie.Run(image, p.Frame, far, p.Target, p.TargetBelow, opening, duration, p.Scale, handoff, completion);
        }
        else
        {
            _genie.RunSpring(image, p.Frame, p.Target, opening, _slowMotion ? 5 : 1, p.Scale, handoff, completion);
        }
    }

    private void FinishAnimation()
    {
        _animating = false;
        _slowMotion = false;
        if (!_onScreen)
        {
            ShowSettings = false;
        }
        else
        {
            ContentChanged();
        }
        Reconcile();
    }

    // MARK: Layout

    private readonly record struct Placement(Rect Frame, Point Target, bool TargetBelow, double Scale, float ClippedBottom);

    /// <summary>Measures the card and places it next to the icon, inside the screen's work area.</summary>
    private Placement Place()
    {
        var icon = _iconRect();
        Native.POINT anchor;
        if (icon is { } r)
        {
            anchor = new Native.POINT { X = r.Left + r.Width / 2, Y = r.Top + r.Height / 2 };
        }
        else
        {
            Native.GetCursorPos(out anchor);
        }
        nint monitor = Native.MonitorFromPoint(anchor, 2 /* MONITOR_DEFAULTTONEAREST */);
        var info = new Native.MONITORINFO { cbSize = (uint)System.Runtime.InteropServices.Marshal.SizeOf<Native.MONITORINFO>() };
        Native.GetMonitorInfo(monitor, ref info);
        double scale = Native.GetDpiForMonitor(monitor, 0, out uint dpi, out _) == 0 ? dpi / 96.0 : 1;

        var work = new Rect(info.rcWork.Left / scale, info.rcWork.Top / scale, info.rcWork.Width / scale, info.rcWork.Height / scale);
        double iconX = (icon?.Left + (icon?.Width ?? 0) / 2.0 ?? anchor.X) / scale;
        double iconTop = (icon?.Top ?? anchor.Y) / scale, iconBottom = (icon?.Bottom ?? anchor.Y) / scale;
        bool below = iconTop >= work.Y + work.Height / 2;   // the icon is under the card: a bottom taskbar

        _contentHeight = _card.Scene.Measure(_inputs()) - CardScene.InsetTop - CardScene.InsetBottom;
        double width = CardScene.WindowWidth;
        double minX = work.X + 8 - CardScene.InsetLeading;
        double maxX = work.Right - 8 - (width - CardScene.InsetTrailing);
        double x = Math.Clamp(iconX - width / 2, minX, Math.Max(minX, maxX));
        Rect frame;
        float clipped = 0;
        Point target;
        if (below)
        {
            // Stand on the taskbar. The shadow room below the card is cut at the taskbar's edge, so the
            // window never covers (and never blocks clicks on) the taskbar.
            double cardBottom = work.Bottom - 8;
            double top = cardBottom - _contentHeight - CardScene.InsetTop;
            double height = work.Bottom - top;
            clipped = (float)(CardScene.InsetTop + _contentHeight + CardScene.InsetBottom - height);
            frame = new Rect(Math.Round(x), Math.Round(top), width, Math.Ceiling(height));
            target = icon is null ? new Point(frame.X + width / 2, work.Bottom) : new Point(iconX, iconTop + 4);
        }
        else
        {
            double cardTop = work.Y + 8;
            double top = cardTop - CardScene.InsetTop;
            frame = new Rect(Math.Round(x), Math.Round(top), width, Math.Ceiling(CardScene.InsetTop + _contentHeight + CardScene.InsetBottom));
            target = icon is null ? new Point(frame.X + width / 2, work.Y) : new Point(iconX, iconBottom - 4);
        }
        return new Placement(frame, target, below, scale, clipped);
    }

    /// <summary>The card's content grew or shrank (a row of apps arrived, a line wrapped): fit the window to it.</summary>
    public void ContentChanged()
    {
        if (!_onScreen || _animating)
        {
            return;
        }
        float height = _card.Scene.Measure(_inputs()) - CardScene.InsetTop - CardScene.InsetBottom;
        if (Math.Abs(height - _contentHeight) < 0.5f)
        {
            return;
        }
        if (height > _contentHeight)
        {
            Resize(height);
        }
        else
        {
            // Let the card finish collapsing before the (transparent) window shrinks under it.
            GenieAnimator.After(0.3, () =>
            {
                if (_onScreen && !_animating)
                {
                    Resize(_card.Scene.Measure(_inputs()) - CardScene.InsetTop - CardScene.InsetBottom);
                }
            });
        }
    }

    private void Resize(float height)
    {
        _contentHeight = height;
        var p = _placement;
        var f = p.Frame;
        Rect frame;
        if (p.TargetBelow)
        {
            // Keep the bottom on the taskbar; grow upward.
            double bottom = f.Bottom;
            double cardBottom = bottom + p.ClippedBottom - CardScene.InsetBottom;
            double top = cardBottom - height - CardScene.InsetTop;
            frame = new Rect(f.X, Math.Round(top), f.Width, Math.Ceiling(bottom - top));
        }
        else
        {
            frame = new Rect(f.X, f.Y, f.Width, Math.Ceiling(CardScene.InsetTop + height + CardScene.InsetBottom));
        }
        _placement = p with { Frame = frame };
        _card.SetFrame(frame, p.Scale, height);
    }
}
