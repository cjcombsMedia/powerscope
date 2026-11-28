using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using PowerScope.Shell;

namespace PowerScope;

/// <summary>
/// Entry point. One copy of CJ's PowerScope runs per user; a second launch asks the running copy to open
/// the card and exits.
///
///   --open                 open the card once started
///   --anchor x,y,w,h       with --open: open it beside this screen rectangle (pixels) instead of the tray
///                          icon; CJ's Tools' floating battery item passes its own place
///   --quit                 ask the running copy to quit (the installer uses this before updating)
///   --debug-render &lt;dir&gt;  write the card, settings and tray icons as PNGs, with no window, and exit
/// </summary>
public static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        WinRT.ComWrappersSupport.InitializeComWrappers();
        int render = Array.IndexOf(args, "--debug-render");
        if (render >= 0 && render + 1 < args.Length)
        {
            return Debug.DebugRender.Run(args[render + 1]);
        }

        bool quit = args.Contains("--quit");
        if (!SingleInstance.TryClaim())
        {
            SingleInstance.HandOff(quit, AnchorFrom(args));
            return 0;
        }
        if (quit)
        {
            SingleInstance.Release();   // nothing running to quit
            return 0;
        }

        Application.Start(init =>
        {
            var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
            SynchronizationContext.SetSynchronizationContext(context);
            _ = new App(args);
        });
        SingleInstance.Release();
        return 0;
    }

    /// <summary>The --anchor rectangle, if one was given and reads right.</summary>
    internal static Native.RECT? AnchorFrom(string[] args)
    {
        int i = Array.IndexOf(args, "--anchor");
        if (i < 0 || i + 1 >= args.Length || Core.Motion.CardAnchor.Parse(args[i + 1]) is not { } r)
        {
            return null;
        }
        return new Native.RECT { Left = r.X, Top = r.Y, Right = r.X + r.Width, Bottom = r.Y + r.Height };
    }
}
