using System.Runtime.InteropServices;

namespace PowerScope.Shell;

/// <summary>Desktop Window Manager settings for the card and the genie overlay.</summary>
internal static partial class Dwm
{
    private const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
    private const int DWMWA_BORDER_COLOR = 34;
    private const int DWMWCP_DONOTROUND = 1;
    private const uint DWMWA_COLOR_NONE = 0xFFFFFFFE;

    [StructLayout(LayoutKind.Sequential)]
    private struct Margins
    {
        public int Left, Right, Top, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BlurBehind
    {
        public uint dwFlags;
        public int fEnable;
        public nint hRgnBlur;
        public int fTransitionOnMaximized;
    }

    /// <summary>
    /// No frame, no system corners, no border, and the window's alpha channel honored: the content draws
    /// its own shape. (Blur-behind with an empty region turns on per-pixel alpha without any blur.)
    /// </summary>
    public static void MakeFrameless(nint hwnd, bool clickThrough = false)
    {
        // A popup window: no caption, no sizing frame, no 1 px edge, not in the taskbar or Alt+Tab.
        SetWindowLongPtr(hwnd, GWL_STYLE, unchecked((nint)0x8000_0000L));                       // WS_POPUP
        nint ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
        ex = (ex | 0x80 /* WS_EX_TOOLWINDOW */) & ~0x4_0000 /* WS_EX_APPWINDOW */;
        if (clickThrough)
        {
            ex |= 0x20 /* WS_EX_TRANSPARENT */ | 0x0800_0000 /* WS_EX_NOACTIVATE */;
        }
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex);
        SetWindowPos(hwnd, -1 /* HWND_TOPMOST */, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010 | 0x0020);  // NOSIZE|NOMOVE|NOACTIVATE|FRAMECHANGED
        int corner = DWMWCP_DONOTROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref corner, sizeof(int));
        uint none = DWMWA_COLOR_NONE;
        DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, ref none, sizeof(uint));
        var margins = new Margins { Left = -1, Right = -1, Top = -1, Bottom = -1 };
        DwmExtendFrameIntoClientArea(hwnd, ref margins);
        nint region = CreateRectRgn(0, 0, -1, -1);
        var blur = new BlurBehind { dwFlags = 0x1 | 0x2, fEnable = 1, hRgnBlur = region };
        DwmEnableBlurBehindWindow(hwnd, ref blur);
        DeleteObject(region);
    }

    private const int GWL_STYLE = -16, GWL_EXSTYLE = -20;

    [LibraryImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    private static partial nint SetWindowLongPtr(nint hwnd, int index, nint value);

    [LibraryImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static partial nint GetWindowLongPtr(nint hwnd, int index);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetWindowPos(nint hwnd, nint after, int x, int y, int cx, int cy, uint flags);

    /// <summary>Puts the window above every other always-on-top window, without activating it.</summary>
    public static void BringToTop(nint hwnd) =>
        SetWindowPos(hwnd, -1 /* HWND_TOPMOST */, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);   // NOSIZE|NOMOVE|NOACTIVATE

    [LibraryImport("dwmapi.dll")]
    private static partial int DwmSetWindowAttribute(nint hwnd, int attribute, ref int value, int size);

    [LibraryImport("dwmapi.dll")]
    private static partial int DwmSetWindowAttribute(nint hwnd, int attribute, ref uint value, int size);

    [LibraryImport("dwmapi.dll")]
    private static partial int DwmExtendFrameIntoClientArea(nint hwnd, ref Margins margins);

    [LibraryImport("dwmapi.dll")]
    private static partial int DwmEnableBlurBehindWindow(nint hwnd, ref BlurBehind blur);

    [LibraryImport("gdi32.dll")]
    private static partial nint CreateRectRgn(int left, int top, int right, int bottom);

    [LibraryImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool DeleteObject(nint obj);
}
