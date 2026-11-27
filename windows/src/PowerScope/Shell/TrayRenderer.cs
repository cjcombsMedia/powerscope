using System.Globalization;
using Microsoft.Graphics.Canvas;
using Microsoft.Win32;
using PowerScope.Card;
using PowerScope.Core.Model;

namespace PowerScope.Shell;

/// <summary>
/// Keeps the tray icon in step with the reading, the Mac's StatusItemController: redraws only when what
/// the icon shows changes (most reads change nothing), keeps each drawn state in a small cache, and draws
/// nothing while paused (screens off, PC asleep); anything that arrives meanwhile is drawn once on resume.
/// </summary>
internal sealed unsafe class TrayRenderer : IDisposable
{
    private readonly TrayIcon _tray;
    private readonly Dictionary<string, nint> _icons = [];
    private string? _lastKey;
    private string? _lastTip;
    private bool _needsRender;
    private bool _paused;

    public TrayRenderer(TrayIcon tray) => _tray = tray;

    public bool Paused
    {
        get => _paused;
        set
        {
            _paused = value;
            if (!value && _needsRender && _lastReading is not null)
            {
                Render(_lastReading, _lastColors, _lastShowPercent, force: false);
            }
        }
    }

    private PowerSnapshot? _lastReading;
    private ChargeColors _lastColors;
    private bool _lastShowPercent;

    /// <summary>The taskbar's own light/dark setting (separate from apps' on Windows 11).</summary>
    public static bool LightTaskbar => ReadThemeFlag("SystemUsesLightTheme");

    /// <summary>The apps' light/dark setting, which the card follows.</summary>
    public static bool LightApps => ReadThemeFlag("AppsUseLightTheme");

    private static bool ReadThemeFlag(string name)
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
        return key?.GetValue(name) is int v && v == 1;
    }

    public void Render(PowerSnapshot r, ChargeColors colors, bool showPercent, bool force)
    {
        _lastReading = r;
        _lastColors = colors;
        _lastShowPercent = showPercent;
        if (_paused)
        {
            _needsRender = true;
            return;
        }
        _needsRender = false;
        double? percent = r.HasBattery ? r.ChargePercent : null;
        var overlay = r.State switch
        {
            PowerState.Charging => TrayGlyph.Overlay.Bolt,
            PowerState.Holding or PowerState.Full or PowerState.DrainingOnAdapter => TrayGlyph.Overlay.Plug,
            _ => TrayGlyph.Overlay.None,
        };
        var level = colors.Level(percent ?? 100);
        bool light = LightTaskbar;
        uint dpi = Native.GetDpiForSystem();
        int size = Native.GetSystemMetricsForDpi(Native.SM_CXSMICON, dpi);
        int shown = percent is double p ? (int)Math.Round(p, MidpointRounding.AwayFromZero) : -1;
        string key = string.Create(CultureInfo.InvariantCulture, $"{shown}|{overlay}|{level}|{showPercent}|{light}|{size}");

        string summary = r.State switch
        {
            PowerState.Charging => "Charging",
            PowerState.Holding => "Plugged in, not charging",
            PowerState.Full => "Fully charged",
            PowerState.DrainingOnAdapter => "Plugged in, battery draining",
            PowerState.OnBattery => "On battery",
            PowerState.NoBattery => "No battery",
            _ => "Reading…",
        };
        string tip = percent is null ? $"{CardScene.BrandName}: {summary}" : $"{CardScene.BrandName}: {shown}%, {summary.ToLowerInvariant()}";

        if (!force && key == _lastKey && tip == _lastTip)
        {
            return;
        }
        if (!_icons.TryGetValue(key, out nint icon))
        {
            var theme = light ? Theme.Light : Theme.Dark;
            byte[] pixels = TrayGlyph.Render(CanvasDevice.GetSharedDevice(), size, percent, theme.Level(level), overlay, showPercent, light);
            icon = CreateIcon(pixels, size);
            if (_icons.Count >= 64)
            {
                Clear();
            }
            _icons[key] = icon;
        }
        _lastKey = key;
        _lastTip = tip;
        _tray.SetIcon(icon, tip);
    }

    /// <summary>Theme or scale changed: forget the drawn icons and draw again.</summary>
    public void Refresh()
    {
        Clear();
        _lastKey = null;
        if (_lastReading is not null)
        {
            Render(_lastReading, _lastColors, _lastShowPercent, force: true);
        }
    }

    private static nint CreateIcon(byte[] bgra, int size)
    {
        var header = new Native.BITMAPINFOHEADER
        {
            biSize = (uint)sizeof(Native.BITMAPINFOHEADER),
            biWidth = size,
            biHeight = -size,
            biPlanes = 1,
            biBitCount = 32,
        };
        nint color = Native.CreateDIBSection(0, in header, 0, out void* bits, 0, 0);
        if (color == 0)
        {
            return 0;
        }
        // Win2D gives premultiplied alpha; icons want straight alpha.
        byte* dst = (byte*)bits;
        for (int i = 0; i < bgra.Length; i += 4)
        {
            byte a = bgra[i + 3];
            dst[i + 3] = a;
            dst[i] = a == 0 ? (byte)0 : (byte)Math.Min(255, bgra[i] * 255 / a);
            dst[i + 1] = a == 0 ? (byte)0 : (byte)Math.Min(255, bgra[i + 1] * 255 / a);
            dst[i + 2] = a == 0 ? (byte)0 : (byte)Math.Min(255, bgra[i + 2] * 255 / a);
        }
        // An all-zero AND mask: the alpha channel alone decides what shows.
        byte[] maskBits = new byte[(size + 15) / 16 * 2 * size];
        nint mask;
        fixed (byte* m = maskBits)
        {
            mask = Native.CreateBitmap(size, size, 1, 1, m);
        }
        var info = new Native.ICONINFO { fIcon = 1, hbmColor = color, hbmMask = mask };
        nint icon = Native.CreateIconIndirect(in info);
        Native.DeleteObject(color);
        Native.DeleteObject(mask);
        return icon;
    }

    private void Clear()
    {
        foreach (nint icon in _icons.Values)
        {
            // The tray keeps its own copy of the current icon, so ours can go.
            Native.DestroyIcon(icon);
        }
        _icons.Clear();
    }

    public void Dispose() => Clear();
}
