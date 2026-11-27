using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using PowerScope.Shell;

namespace PowerScope;

/// <summary>
/// Entry point. One copy of CJ's PowerScope runs per user; a second launch asks the running copy to open
/// the card and exits.
///
///   --open                 open the card once started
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
            SingleInstance.HandOff(quit);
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
}
