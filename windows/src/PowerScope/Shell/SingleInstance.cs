namespace PowerScope.Shell;

/// <summary>
/// One running copy per user. The first copy owns a named mutex; a later launch finds the first copy's
/// tray window, asks it to open the card, and exits.
/// </summary>
internal static unsafe class SingleInstance
{
    private const string MutexName = @"Local\PowerScope.SingleInstance";
    private static Mutex? s_mutex;

    public static bool TryClaim()
    {
        s_mutex = new Mutex(initiallyOwned: false, MutexName);
        try
        {
            if (s_mutex.WaitOne(TimeSpan.Zero))
            {
                return true;
            }
        }
        catch (AbandonedMutexException)
        {
            return true;   // the previous copy exited without releasing: the slot is ours
        }
        s_mutex.Dispose();
        s_mutex = null;
        return false;
    }

    public static void Release()
    {
        if (s_mutex is null)
        {
            return;
        }
        try
        {
            s_mutex.ReleaseMutex();
        }
        catch (ApplicationException)
        {
            // not owned by this thread; disposing frees it
        }
        s_mutex.Dispose();
        s_mutex = null;
    }

    /// <summary>Asks the running copy to open its card (or, with <paramref name="quit"/>, to quit).</summary>
    public static void HandOff(bool quit)
    {
        nint target = 0;
        for (int attempt = 0; attempt < 20 && target == 0; attempt++)
        {
            target = Native.FindWindow(TrayIcon.WindowClassName, null);
            if (target == 0)
            {
                Thread.Sleep(100);
            }
        }
        if (target == 0)
        {
            return;
        }
        Native.AllowSetForegroundWindow(Native.ASFW_ANY);
        var data = new Native.COPYDATASTRUCT { dwData = quit ? TrayIcon.CopyDataOpen + 1 : TrayIcon.CopyDataOpen };
        Native.SendMessage(target, Native.WM_COPYDATA, Environment.ProcessId, (nint)(&data));
    }
}
