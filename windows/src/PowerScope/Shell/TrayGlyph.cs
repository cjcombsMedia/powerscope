using System.Globalization;
using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Geometry;
using Microsoft.Graphics.Canvas.Text;
using PowerScope.Card;
using Windows.UI;
using Windows.UI.Text;

namespace PowerScope.Shell;

/// <summary>
/// The taskbar battery: the Mac's menu bar glyph, square for the notification area. An outline in the
/// taskbar's text color, a fill in the charge color, and a bolt (charging) or plug (plugged in, not
/// charging) knocked out of the middle. With "Show percentage" on, the number sits inside the battery
/// (a notification-area icon is square, so it can't sit beside it as it does on the Mac) and the bolt
/// or plug moves to a small badge in the corner.
/// </summary>
internal static class TrayGlyph
{
    public enum Overlay
    {
        None,
        Bolt,
        Plug,
    }

    /// <summary>Draws the glyph into a square of <paramref name="size"/> pixels and returns BGRA pixels (premultiplied).</summary>
    public static byte[] Render(CanvasDevice device, int size, double? percent, Color fill, Overlay overlay, bool showPercent, bool lightTaskbar)
    {
        using var target = new CanvasRenderTarget(device, size, size, 96);
        using (var ds = target.CreateDrawingSession())
        {
            ds.Clear(Color.FromArgb(0, 0, 0, 0));
            Draw(ds, size, percent, fill, overlay, showPercent, lightTaskbar);
        }
        return target.GetPixelBytes();
    }

    public static void Draw(CanvasDrawingSession ds, float size, double? percent, Color fill, Overlay overlay, bool showPercent, bool lightTaskbar)
    {
        var ink = lightTaskbar ? Color.FromArgb(255, 0, 0, 0) : Color.FromArgb(255, 255, 255, 255);
        float k = size / 16f;
        bool digits = showPercent && percent is not null;

        // The Mac's 27 × 13 point glyph, scaled to the icon's width.
        bool badge = digits && overlay != Overlay.None;
        // With the number showing, the bolt or plug takes the place of the battery's tip.
        float bodyW = (badge ? 12.4f : 13.4f) * k, bodyH = (digits ? 8.6f : 7.6f) * k;
        float bx = 0.5f * k, by = (size - bodyH) / 2;
        float radius = 2.3f * k;
        float line = Math.Max(1, 0.85f * k);
        var body = new Windows.Foundation.Rect(bx + line / 2, by + line / 2, bodyW - line, bodyH - line);
        ds.DrawRoundedRectangle(body, radius, radius, Theme.WithAlpha(ink, digits ? 0.55 : 0.5), line);
        float capH = bodyH * 0.38f;
        if (!badge)
        {
            ds.FillRoundedRectangle(new Windows.Foundation.Rect(bx + bodyW + 0.6f * k, (size - capH) / 2, 1.3f * k, capH), 0.6f * k, 0.6f * k,
                Theme.WithAlpha(ink, 0.5));
        }

        float pad = line + Math.Max(0.6f, 0.75f * k);
        var inner = new Windows.Foundation.Rect(bx + pad, by + pad, bodyW - 2 * pad, bodyH - 2 * pad);
        if (percent is double p)
        {
            double fraction = Math.Clamp(p / 100, 0, 1);
            // Keep a sliver visible near empty, so a nearly flat battery still shows red.
            double w = Math.Max(fraction > 0 ? 1.2 * k : 0, inner.Width * fraction);
            ds.FillRoundedRectangle(new Windows.Foundation.Rect(inner.X, inner.Y, w, inner.Height), 1.1f * k, 1.1f * k, fill);
        }

        if (digits)
        {
            string text = ((int)Math.Round(percent!.Value, MidpointRounding.AwayFromZero)).ToString(CultureInfo.InvariantCulture);
            float fontSize = (text.Length >= 3 ? 6.2f : 7.4f) * k;
            using var format = new CanvasTextFormat
            {
                FontFamily = "Segoe UI Variable Small",
                FontSize = fontSize,
                FontWeight = new FontWeight(800),
                HorizontalAlignment = CanvasHorizontalAlignment.Center,
            };
            using var layout = new CanvasTextLayout(ds, text, format, (float)inner.Width + 4 * k, size);
            var ink2 = layout.DrawBounds;
            float tx = (float)(inner.X + inner.Width / 2 - (inner.Width + 4 * k) / 2);
            float ty = (float)(by + bodyH / 2 - (ink2.Y + ink2.Height / 2));
            using var geometry = CanvasGeometry.CreateText(layout).Transform(Matrix3x2.CreateTranslation(tx, ty));
            ds.FillGeometry(geometry, ink);
            if (badge)
            {
                float gx = bx + bodyW + 1.85f * k, gy = size / 2f;
                var glyph = overlay == Overlay.Bolt ? Bolt(ds, gx, gy, 3.4f * k, 8.4f * k) : Plug(ds, gx, gy, 3.3f * k, 7.4f * k);
                ds.FillGeometry(glyph, ink);
            }
            return;
        }

        float cx = bx + bodyW / 2, cy = by + bodyH / 2;
        switch (overlay)
        {
            case Overlay.Bolt:
                Knockout(ds, Bolt(ds, cx, cy, 4.3f * k, 6.6f * k), ink, 0.65f * k);
                break;
            case Overlay.Plug:
                Knockout(ds, Plug(ds, cx, cy, 4.0f * k, 5.6f * k), ink, 0.65f * k);
                break;
        }
    }

    /// <summary>Cuts a halo out of whatever is under the glyph, then fills the glyph, like the system battery.</summary>
    private static void Knockout(CanvasDrawingSession ds, CanvasGeometry glyph, Color ink, float halo)
    {
        var blend = ds.Blend;
        ds.Blend = CanvasBlend.Copy;
        using (var outline = glyph.Stroke(halo * 2, new CanvasStrokeStyle { LineJoin = CanvasLineJoin.Round }))
        {
            ds.FillGeometry(outline, Color.FromArgb(0, 0, 0, 0));
        }
        ds.Blend = blend;
        ds.FillGeometry(glyph, ink);
    }

    private static CanvasGeometry Bolt(ICanvasResourceCreator rc, float cx, float cy, float w, float h)
    {
        (float X, float Y)[] unit = [(0.64f, 0f), (0.05f, 0.57f), (0.45f, 0.57f), (0.34f, 1f), (0.95f, 0.41f), (0.55f, 0.41f)];
        return CanvasGeometry.CreatePolygon(rc, unit.Select(p => new Vector2(cx - w / 2 + p.X * w, cy - h / 2 + p.Y * h)).ToArray());
    }

    /// <summary>A two-prong plug, prongs up, with a short cord (the Mac glyph's plug).</summary>
    private static CanvasGeometry Plug(ICanvasResourceCreator rc, float cx, float cy, float w, float h)
    {
        float x = cx - w / 2, y = cy - h / 2;
        var head = CanvasGeometry.CreateRoundedRectangle(rc, x, y + h * 0.32f, w, h * 0.38f, w * 0.22f, w * 0.22f);
        float prong = w * 0.18f;
        var left = CanvasGeometry.CreateRectangle(rc, x + w * 0.2f, y, prong, h * 0.34f);
        var right = CanvasGeometry.CreateRectangle(rc, x + w * 0.8f - prong, y, prong, h * 0.34f);
        var cord = CanvasGeometry.CreateRectangle(rc, cx - w * 0.11f, y + h * 0.68f, w * 0.22f, h * 0.32f);
        return head.CombineWith(left, Matrix3x2.Identity, CanvasGeometryCombine.Union)
            .CombineWith(right, Matrix3x2.Identity, CanvasGeometryCombine.Union)
            .CombineWith(cord, Matrix3x2.Identity, CanvasGeometryCombine.Union);
    }
}
