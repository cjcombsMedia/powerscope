using System.Globalization;

namespace PowerScope.Core.Motion;

/// <summary>Which side of the anchor the card opens on.</summary>
public enum CardSide
{
    Below,
    Above,
    Left,
    Right,
}

/// <summary>Where the card goes: its top-left corner (DIPs) and the side of the anchor it is on.</summary>
public readonly record struct AnchorPlacement(double X, double Y, CardSide Side);

/// <summary>
/// Places the card beside something on the desktop that asked for it, such as CJ's Tools' floating
/// battery item, rather than beside the tray icon. With the item in the top half of the screen the card
/// opens below it, and in the bottom half above it, when there's room. An item halfway down the screen
/// against its left or right edge gets the card beside it, toward the middle. When neither above nor
/// below fits, the card goes on whichever side has more room. The card always stays inside the work area.
/// </summary>
public static class CardAnchor
{
    public const double Gap = 10, Margin = 8;

    public static AnchorPlacement Place(RectD anchor, RectD work, double cardWidth, double cardHeight)
    {
        double below = work.Bottom - Margin - (anchor.Bottom + Gap);
        double above = anchor.Top - Gap - (work.Top + Margin);
        double right = work.Right - Margin - (anchor.Right + Gap);
        double left = anchor.Left - Gap - (work.Left + Margin);

        double down = (anchor.CenterY - work.Top) / work.Height;     // 0 at the top, 1 at the bottom
        double across = (anchor.CenterX - work.Left) / work.Width;
        bool middleBand = down is > 1 / 3.0 and < 2 / 3.0;
        bool atEdge = across is < 0.25 or > 0.75;

        CardSide side;
        if (middleBand && atEdge && Math.Max(left, right) >= cardWidth)
        {
            side = across < 0.5 ? CardSide.Right : CardSide.Left;
        }
        else if (down < 0.5 ? below >= cardHeight : above < cardHeight && below >= cardHeight)
        {
            side = CardSide.Below;
        }
        else if (above >= cardHeight)
        {
            side = CardSide.Above;
        }
        else
        {
            side = right >= left ? CardSide.Right : CardSide.Left;
        }

        double minX = work.Left + Margin, maxX = Math.Max(minX, work.Right - Margin - cardWidth);
        double minY = work.Top + Margin, maxY = Math.Max(minY, work.Bottom - Margin - cardHeight);
        return side switch
        {
            CardSide.Below => new(Math.Clamp(anchor.CenterX - cardWidth / 2, minX, maxX), Math.Clamp(anchor.Bottom + Gap, minY, maxY), side),
            CardSide.Above => new(Math.Clamp(anchor.CenterX - cardWidth / 2, minX, maxX), Math.Clamp(anchor.Top - Gap - cardHeight, minY, maxY), side),
            CardSide.Right => new(Math.Clamp(anchor.Right + Gap, minX, maxX), Math.Clamp(anchor.CenterY - cardHeight / 2, minY, maxY), side),
            _ => new(Math.Clamp(anchor.Left - Gap - cardWidth, minX, maxX), Math.Clamp(anchor.CenterY - cardHeight / 2, minY, maxY), side),
        };
    }

    /// <summary>Reads "x,y,width,height" (whole screen pixels, as --anchor gives them); null if it isn't that.</summary>
    public static (int X, int Y, int Width, int Height)? Parse(string? text)
    {
        var parts = text?.Split(',');
        if (parts is not { Length: 4 })
        {
            return null;
        }
        var n = new int[4];
        for (int i = 0; i < 4; i++)
        {
            if (!int.TryParse(parts[i].Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out n[i]))
            {
                return null;
            }
        }
        return n[2] > 0 && n[3] > 0 ? (n[0], n[1], n[2], n[3]) : null;
    }
}
