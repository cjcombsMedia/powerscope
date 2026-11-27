using Microsoft.Graphics.Canvas;
using PowerScope.Card;
using PowerScope.Core.Model;
using PowerScope.Core.Power;
using Windows.UI;

namespace PowerScope.Debug;

/// <summary>
/// <c>PowerScope.exe --debug-render &lt;folder&gt;</c>: draws the card for several power states, the settings
/// page and the tray icons to PNG files, with no window on screen. The same drawing code as the live
/// card, so what's checked here is what people see.
/// </summary>
internal static class DebugRender
{
    public static int Run(string folder)
    {
        Directory.CreateDirectory(folder);
        var device = CanvasDevice.GetSharedDevice();
        var now = DateTimeOffset.Now;
        var history = MakeHistory(now);

        var states = new (string Name, PowerSnapshot Reading)[]
        {
            ("charging", Charging(now)),
            ("full-on-adapter", Full(now)),
            ("holding-charge-limit", Holding(now)),
            ("on-battery", OnBattery(now)),
            ("draining-on-adapter", Draining(now)),
            ("this-pc-now", ReadTwice()),
        };
        var apps = new List<AppEnergy>
        {
            new("brave", "Brave Browser", 5.9, null),
            new("amd", "AMD Software: Host Application", 2.0, null),
            new("claude", "Claude", 1.4, null),
            new("dwm", "Desktop Window Manager", 1.1, null),
            new("system", "System", 0.4, null),
        };
        foreach (bool dark in new[] { true, false })
        {
            foreach (var (name, reading) in states)
            {
                var inputs = new CardInputs
                {
                    Reading = reading,
                    History = history,
                    SampleCount = 10,
                    TopApps = apps,
                    AppsWatts = 11.2,
                    Snapshot = true,
                    Version = "1.0.0",
                    Now = now,
                };
                Save(device, inputs, dark, Path.Combine(folder, $"card-{name}-{(dark ? "dark" : "light")}.png"));
            }
            var settings = new CardInputs
            {
                Reading = Charging(now),
                History = history,
                ShowSettings = true,
                Snapshot = true,
                Version = "1.0.0",
                Colors = new ChargeColors(60, 20),
                HideWindowsBattery = true,
                ExplorerRestartPending = true,
                Now = now,
            };
            Save(device, settings, dark, Path.Combine(folder, $"settings-{(dark ? "dark" : "light")}.png"));
        }
        Bench(device, new CardInputs { Reading = Charging(now), History = history, TopApps = apps, AppsWatts = 11.2, Version = "1.0.0", Now = now });
        TraySheet(device, Path.Combine(folder, "tray-icons.png"));
        GenieFrames(device, Charging(now), history, apps, folder);
        AppIcon(device, Path.Combine(folder, "AppIcon.ico"));
        Console.WriteLine($"Wrote card renders to {folder}");
        return 0;
    }

    /// <summary>
    /// How long a frame takes on the CPU: full redraws (numbers rolling) and moving-only frames (flow dots
    /// over the cached still image). Printed, not saved.
    /// </summary>
    private static void Bench(CanvasDevice device, CardInputs inputs)
    {
        var scene = new CardScene(device) { Theme = Theme.Dark };
        float height = scene.Measure(inputs);
        using var target = new CanvasRenderTarget(device, CardScene.WindowWidth, height, 96);
        using var cache = new CanvasRenderTarget(device, CardScene.WindowWidth, height, 96);
        const int frames = 120;
        var watch = System.Diagnostics.Stopwatch.StartNew();
        for (int i = 0; i < frames; i++)
        {
            // A new reading every frame keeps the digits rolling: the worst case.
            var changing = inputs with { Reading = inputs.Reading with { SystemLoadW = 30 + i % 10, IncomingW = 80 + i % 7 }, SampleCount = i };
            using var ds = target.CreateDrawingSession();
            scene.Draw(ds, changing, i / 60.0);
        }
        device.Trim();
        double full = watch.Elapsed.TotalMilliseconds / frames;
        using (var cs = cache.CreateDrawingSession())
        {
            scene.Draw(cs, inputs, 10, ScenePass.Static);
        }
        watch.Restart();
        for (int i = 0; i < frames; i++)
        {
            using var ds = target.CreateDrawingSession();
            ds.DrawImage(cache);
            scene.Draw(ds, inputs, 10 + i / 45.0, ScenePass.Dynamic);
        }
        double moving = watch.Elapsed.TotalMilliseconds / frames;
        watch.Restart();
        for (int i = 0; i < frames; i++)
        {
            using var ds = target.CreateDrawingSession();
            scene.Draw(ds, inputs, 20 + i / 60.0);
        }
        double still = watch.Elapsed.TotalMilliseconds / frames;
        watch.Restart();
        for (int i = 0; i < frames; i++)
        {
            scene.Measure(inputs);
        }
        double layout = watch.Elapsed.TotalMilliseconds / frames;
        Console.WriteLine($"bench: rolling full frame {full:0.00} ms, still full frame {still:0.00} ms, layout only {layout:0.00} ms, moving-only frame {moving:0.00} ms (CPU side)");
    }

    /// <summary>
    /// The app icon as a Windows .ico (16 to 256 px, PNG-compressed), drawn from the same shapes as the Mac
    /// and iPhone icon (tools/make-icon.py). Copy it to windows/src/PowerScope/Assets/AppIcon.ico.
    /// </summary>
    private static void AppIcon(CanvasDevice device, string path)
    {
        int[] sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256];
        var images = new List<byte[]>();
        foreach (int s in sizes)
        {
            using var target = new CanvasRenderTarget(device, s, s, 96);
            using (var ds = target.CreateDrawingSession())
            {
                ds.Clear(Color.FromArgb(0, 0, 0, 0));
                // A small inset at large sizes, like other Windows app icons; edge to edge when tiny.
                float inset = s >= 48 ? s * 0.06f : 0;
                BrandMark.Draw(ds, inset, inset, s - 2 * inset, dark: false, Theme.Light, hairline: false);
            }
            using var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            target.SaveAsync(stream, CanvasBitmapFileFormat.Png).AsTask().GetAwaiter().GetResult();
            var bytes = new byte[stream.Size];
            using (var reader = new Windows.Storage.Streams.DataReader(stream.GetInputStreamAt(0)))
            {
                reader.LoadAsync((uint)stream.Size).AsTask().GetAwaiter().GetResult();
                reader.ReadBytes(bytes);
            }
            images.Add(bytes);
        }
        using var file = File.Create(path);
        using var w = new BinaryWriter(file);
        w.Write((ushort)0);
        w.Write((ushort)1);
        w.Write((ushort)sizes.Length);
        int offset = 6 + 16 * sizes.Length;
        for (int i = 0; i < sizes.Length; i++)
        {
            w.Write((byte)(sizes[i] >= 256 ? 0 : sizes[i]));
            w.Write((byte)(sizes[i] >= 256 ? 0 : sizes[i]));
            w.Write((byte)0);
            w.Write((byte)0);
            w.Write((ushort)1);
            w.Write((ushort)32);
            w.Write(images[i].Length);
            w.Write(offset);
            offset += images[i].Length;
        }
        foreach (var image in images)
        {
            w.Write(image);
        }
    }

    /// <summary>
    /// The genie at five points of its travel, pouring into an icon on a bottom taskbar, drawn strip by strip
    /// from the same geometry the compositor animates.
    /// </summary>
    private static void GenieFrames(CanvasDevice device, PowerSnapshot reading, List<PowerSample> history, List<AppEnergy> apps, string folder)
    {
        var inputs = new CardInputs { Reading = reading, History = history, TopApps = apps, AppsWatts = 11.2, Snapshot = true, Revealed = false, Version = "1.0.0" };
        var scene = new CardScene(device) { Theme = Theme.Dark };
        scene.Anim.Frozen = true;
        float height = scene.Measure(inputs) - 22;   // clipped at the taskbar, as on screen
        using var card = Card.CardWindow.Snapshot(inputs, Theme.Dark, CardScene.WindowWidth, height, 1);
        // A 600 × 1100 slice of screen: the card stands on a taskbar at y = 1060, the icon at x = 470.
        const float screenW = 600, screenH = 1100, taskbarY = 1060;
        var panel = new Core.Motion.RectD(70, taskbarY - height, CardScene.WindowWidth, height);
        var geometry = new Core.Motion.GenieGeometry(panel, panel.Top + CardScene.InsetTop, 470, taskbarY + 12, Card.GenieAnimator.TargetWidth, screenH, targetBelow: true);
        int count = Math.Clamp((int)(panel.Height / 1.5), 16, 300);
        foreach (double p in new[] { 0.0, 0.25, 0.5, 0.75, 0.95 })
        {
            using var target = new CanvasRenderTarget(device, screenW, screenH, 96);
            using (var ds = target.CreateDrawingSession())
            {
                ds.Clear(Color.FromArgb(255, 40, 44, 52));
                ds.FillRectangle(0, taskbarY, screenW, screenH - taskbarY, Color.FromArgb(255, 20, 20, 22));
                ds.FillRectangle(462, taskbarY + 12, 16, 16, Color.FromArgb(255, 48, 209, 88));
                using var layer = ds.CreateLayer((float)Core.Motion.GenieGeometry.Opacity(p));
                for (int i = 0; i < count; i++)
                {
                    double top = panel.Top + panel.Height * i / count, bottom = panel.Top + panel.Height * (i + 1) / count;
                    var f = geometry.Frame(top, bottom, p);
                    ds.DrawImage(card, new Windows.Foundation.Rect(f.X, f.Y, f.Width, f.Height),
                        new Windows.Foundation.Rect(0, top - panel.Top, CardScene.WindowWidth, bottom - top));
                }
            }
            target.SaveAsync(Path.Combine(folder, $"genie-{(int)(p * 100):000}.png")).AsTask().GetAwaiter().GetResult();
        }
    }

    /// <summary>Every tray state at 100–200% scale, actual pixels enlarged 6×, on dark and light taskbars.</summary>
    private static void TraySheet(CanvasDevice device, string path)
    {
        int[] sizes = [16, 20, 24, 32];
        var cases = new (double Percent, ChargeLevel Level, Shell.TrayGlyph.Overlay Overlay)[]
        {
            (55, ChargeLevel.High, Shell.TrayGlyph.Overlay.Bolt),
            (80, ChargeLevel.High, Shell.TrayGlyph.Overlay.Plug),
            (100, ChargeLevel.High, Shell.TrayGlyph.Overlay.Plug),
            (35, ChargeLevel.Medium, Shell.TrayGlyph.Overlay.None),
            (8, ChargeLevel.Low, Shell.TrayGlyph.Overlay.None),
        };
        const int zoom = 6, cell = 32 * zoom + 12;
        int columns = cases.Length * 2;
        using var sheet = new CanvasRenderTarget(device, columns * cell, sizes.Length * 2 * cell, 96);
        using (var ds = sheet.CreateDrawingSession())
        {
            ds.Clear(Color.FromArgb(255, 128, 128, 128));
            for (int band = 0; band < 2; band++)
            {
                bool light = band == 1;
                var theme = light ? Theme.Light : Theme.Dark;
                for (int si = 0; si < sizes.Length; si++)
                {
                    int s = sizes[si];
                    float rowY = (band * sizes.Length + si) * cell;
                    ds.FillRectangle(0, rowY, columns * cell, cell, light ? Color.FromArgb(255, 238, 238, 238) : Color.FromArgb(255, 32, 32, 32));
                    for (int ci = 0; ci < cases.Length; ci++)
                    {
                        for (int pi = 0; pi < 2; pi++)
                        {
                            var c = cases[ci];
                            byte[] pixels = Shell.TrayGlyph.Render(device, s, c.Percent, theme.Level(c.Level), c.Overlay, pi == 1, light);
                            using var bitmap = CanvasBitmap.CreateFromBytes(device, pixels, s, s, Windows.Graphics.DirectX.DirectXPixelFormat.B8G8R8A8UIntNormalized, 96);
                            float x = (ci * 2 + pi) * cell + 6, y = rowY + 6;
                            ds.DrawImage(bitmap, new Windows.Foundation.Rect(x, y, s * zoom, s * zoom), new Windows.Foundation.Rect(0, 0, s, s), 1,
                                CanvasImageInterpolation.NearestNeighbor);
                            ds.DrawImage(bitmap, new System.Numerics.Vector2(x + s * zoom + 4, y));
                        }
                    }
                }
            }
        }
        sheet.SaveAsync(path).AsTask().GetAwaiter().GetResult();
    }

    private static void Save(CanvasDevice device, CardInputs inputs, bool dark, string path)
    {
        var scene = new CardScene(device) { Theme = dark ? Theme.Dark : Theme.Light };
        scene.Anim.Frozen = true;
        float height = scene.Measure(inputs);
        using var target = new CanvasRenderTarget(device, CardScene.WindowWidth, height, 192);
        using (var ds = target.CreateDrawingSession())
        {
            // A neutral backdrop like a desktop behind the card, so the shadow shows.
            ds.Clear(dark ? Color.FromArgb(255, 30, 30, 34) : Color.FromArgb(255, 222, 224, 230));
            scene.Draw(ds, inputs, 0);
        }
        target.SaveAsync(path).AsTask().GetAwaiter().GetResult();
    }

    private static PowerSnapshot ReadTwice()
    {
        PowerReader.Read();
        Thread.Sleep(1100);
        return PowerReader.Read();
    }

    private static List<PowerSample> MakeHistory(DateTimeOffset now)
    {
        var list = new List<PowerSample>();
        for (int i = 150; i >= 0; i--)
        {
            double t = i / 150.0;
            double inW = 88 + Math.Sin(i * 0.21) * 3 + Math.Sin(i * 0.05) * 2;
            double sys = 33 + Math.Sin(i * 0.17) * 2 + (i is > 30 and < 50 ? 9 : 0);
            list.Add(new PowerSample(now.AddSeconds(-2 * i), inW + t, sys));
        }
        return list;
    }

    private static PowerSnapshot Base(DateTimeOffset now) => new()
    {
        Date = now,
        HasBattery = true,
        FullChargeCapacity = 69165,
        DesignCapacity = 90005,
        RemainingCapacity = 38000,
        BatteryVoltage = 15.7,
        IsLive = true,
        TelemetryDate = now,
        CpuPackageW = 12.4,
    };

    private static PowerSnapshot Charging(DateTimeOffset now) => Base(now) with
    {
        ChargePercent = 55,
        IsCharging = true,
        ExternalConnected = true,
        IncomingW = 88.6,
        SystemLoadW = 33.6,
        BatteryW = 55.0,
        MinutesToFull = 84,
        CycleCount = 11,
        DesignCycleCount = 1000,
        TemperatureC = 33.4,
        Adapter = new AdapterInfo("ROG 280W Power Adapter", 280, 20, 14, false),
    };

    private static PowerSnapshot Full(DateTimeOffset now) => Base(now) with
    {
        ChargePercent = 100,
        IsCharging = false,
        FullyCharged = true,
        ExternalConnected = true,
        IncomingW = 28.8,
        SystemLoadW = 28.8,
        BatteryW = 0,
    };

    /// <summary>This laptop today: held at 80% by the charge limit; Windows reports no system or adapter watts.</summary>
    private static PowerSnapshot Holding(DateTimeOffset now) => Base(now) with
    {
        ChargePercent = 80,
        IsCharging = false,
        ExternalConnected = true,
        ChargeInhibited = true,
        BatteryW = 0,
        CpuPackageW = 20.7,
    };

    private static PowerSnapshot OnBattery(DateTimeOffset now) => Base(now) with
    {
        ChargePercent = 43,
        IsCharging = false,
        ExternalConnected = false,
        IncomingW = 0,
        SystemLoadW = 18.2,
        BatteryW = -18.2,
        MinutesToEmpty = 97,
    };

    private static PowerSnapshot Draining(DateTimeOffset now) => Base(now) with
    {
        ChargePercent = 62,
        IsCharging = false,
        ExternalConnected = true,
        IncomingW = 45,
        SystemLoadW = 61.3,
        BatteryW = -16.3,
        MinutesToEmpty = 140,
    };
}
