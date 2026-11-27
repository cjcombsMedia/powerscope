using Microsoft.Graphics.Canvas;
using Microsoft.UI.Dispatching;
using PowerScope.Card;
using PowerScope.Core.Power;

namespace PowerScope.Shell;

/// <summary>
/// Which apps are using the most power, for the card's list. Samples every 2 s on a background thread,
/// only while the card is on screen, and stops the moment it closes or the PC sleeps.
/// </summary>
internal sealed unsafe class EnergyMeter
{
    public static readonly TimeSpan Interval = TimeSpan.FromSeconds(2);
    public const int MaxRows = 5;

    private readonly DispatcherQueue _queue;
    private readonly Func<double?> _packageWatts;
    private readonly ProcessEnergySampler _sampler = new();
    private readonly Dictionary<string, CanvasBitmap?> _icons = new(StringComparer.OrdinalIgnoreCase);
    private readonly System.Collections.Concurrent.ConcurrentDictionary<string, byte> _attempted = new(StringComparer.OrdinalIgnoreCase);
    private Timer? _timer;
    private int _generation;

    public EnergyMeter(DispatcherQueue queue, Func<double?> packageWatts)
    {
        _queue = queue;
        _packageWatts = packageWatts;
    }

    public IReadOnlyList<AppEnergy> Top { get; private set; } = [];
    /// <summary>Everything attributed to apps over the last interval.</summary>
    public double? TotalWatts { get; private set; }

    public event Action? Changed;

    public void Start()
    {
        if (_timer is not null)
        {
            return;
        }
        _sampler.Reset();
        int generation = ++_generation;
        double? package = _packageWatts();
        _timer = new Timer(_ => Sample(generation, package), null, TimeSpan.Zero, Interval);
    }

    public void Stop()
    {
        if (_timer is null)
        {
            return;
        }
        _timer.Dispose();
        _timer = null;
        _generation++;
        Top = [];
        TotalWatts = null;
    }

    private void Sample(int generation, double? initialPackage)
    {
        double? package = _packageWatts() ?? initialPackage;
        if (_sampler.Sample(package) is not { } result)
        {
            return;
        }
        var rows = result.Rows.Take(MaxRows).ToList();
        var pixels = rows.Select(r => r.ExePath is string exe ? IconPixels(exe) : null).ToList();
        _queue.TryEnqueue(() =>
        {
            if (generation != _generation)
            {
                return;
            }
            var device = CanvasDevice.GetSharedDevice();
            var apps = new List<AppEnergy>(rows.Count);
            for (int i = 0; i < rows.Count; i++)
            {
                var row = rows[i];
                double watts = package is null ? row.CpuPercent / 100 : row.Watts;
                apps.Add(new AppEnergy(row.Key, row.Name, watts, Icon(device, row.ExePath, pixels[i])));
            }
            Top = apps;
            TotalWatts = result.TotalWatts;
            Changed?.Invoke();
        });
    }

    private CanvasBitmap? Icon(CanvasDevice device, string? exe, (byte[] Pixels, int Size)? pixels)
    {
        if (exe is null)
        {
            return null;
        }
        if (_icons.TryGetValue(exe, out var cached))
        {
            return cached;
        }
        if (pixels is not { } p)
        {
            // Extracted by a sample whose result was dropped (the card closed in between): extract again next time.
            _attempted.TryRemove(exe, out _);
            return null;
        }
        if (_icons.Count > 64)
        {
            foreach (var b in _icons.Values)
            {
                b?.Dispose();
            }
            _icons.Clear();
            _attempted.Clear();
        }
        var bitmap = p.Pixels.Length == 0
            ? null
            : CanvasBitmap.CreateFromBytes(device, p.Pixels, p.Size, p.Size, Windows.Graphics.DirectX.DirectXPixelFormat.B8G8R8A8UIntNormalized, 96);
        _icons[exe] = bitmap;
        return bitmap;
    }

    /// <summary>The executable's own icon at 32 px, as premultiplied BGRA.</summary>
    private (byte[] Pixels, int Size)? IconPixels(string exe)
    {
        if (!_attempted.TryAdd(exe, 0))
        {
            return null;   // already extracted (or tried); the UI thread has it cached
        }
        const int size = 32;
        if (Native.PrivateExtractIcons(exe, 0, size, size, out nint icon, out _, 1, 0) == 0 || icon == 0)
        {
            return ([], size);   // no icon in this file: remember that
        }
        try
        {
            if (!Native.GetIconInfo(icon, out var info))
            {
                return ([], size);
            }
            try
            {
                var header = new Native.BITMAPINFOHEADER
                {
                    biSize = (uint)sizeof(Native.BITMAPINFOHEADER),
                    biWidth = size,
                    biHeight = -size,
                    biPlanes = 1,
                    biBitCount = 32,
                };
                var pixels = new byte[size * size * 4];
                nint dc = Native.GetDC(0);
                try
                {
                    fixed (byte* p = pixels)
                    {
                        if (Native.GetDIBits(dc, info.hbmColor, 0, size, p, ref header, 0) == 0)
                        {
                            return ([], size);
                        }
                    }
                }
                finally
                {
                    _ = Native.ReleaseDC(0, dc);
                }
                // Old icons have no alpha: treat them as opaque. Then premultiply for Direct2D.
                bool hasAlpha = false;
                for (int i = 3; i < pixels.Length; i += 4)
                {
                    if (pixels[i] != 0)
                    {
                        hasAlpha = true;
                        break;
                    }
                }
                for (int i = 0; i < pixels.Length; i += 4)
                {
                    byte a = hasAlpha ? pixels[i + 3] : (byte)255;
                    pixels[i] = (byte)(pixels[i] * a / 255);
                    pixels[i + 1] = (byte)(pixels[i + 1] * a / 255);
                    pixels[i + 2] = (byte)(pixels[i + 2] * a / 255);
                    pixels[i + 3] = a;
                }
                return (pixels, size);
            }
            finally
            {
                if (info.hbmColor != 0)
                {
                    Native.DeleteObject(info.hbmColor);
                }
                if (info.hbmMask != 0)
                {
                    Native.DeleteObject(info.hbmMask);
                }
            }
        }
        finally
        {
            Native.DestroyIcon(icon);
        }
    }
}
