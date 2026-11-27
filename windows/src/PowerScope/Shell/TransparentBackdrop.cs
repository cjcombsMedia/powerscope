using System.Runtime.InteropServices;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;

namespace PowerScope.Shell;

/// <summary>
/// A window backdrop of nothing at all: the window is see-through wherever its content doesn't draw,
/// with per-pixel alpha, composed by the GPU like any other window. The card and the genie overlay use
/// it so the card can have the Mac's rounded corners and soft shadow, and the genie can reach past the
/// card's edges toward the icon.
/// </summary>
internal sealed partial class TransparentBackdrop : SystemBackdrop
{
    private static Windows.UI.Composition.Compositor? s_compositor;
    private static nint s_queueController;

    protected override void OnTargetConnected(ICompositionSupportsSystemBackdrop connectedTarget, XamlRoot xamlRoot)
    {
        base.OnTargetConnected(connectedTarget, xamlRoot);
        connectedTarget.SystemBackdrop = Compositor.CreateColorBrush(Windows.UI.Color.FromArgb(0, 0, 0, 0));
    }

    protected override void OnTargetDisconnected(ICompositionSupportsSystemBackdrop disconnectedTarget)
    {
        disconnectedTarget.SystemBackdrop = null;
        base.OnTargetDisconnected(disconnectedTarget);
    }

    /// <summary>The system compositor, which needs a Windows.System dispatcher queue on this thread.</summary>
    private static Windows.UI.Composition.Compositor Compositor
    {
        get
        {
            if (s_compositor is null)
            {
                if (Windows.System.DispatcherQueue.GetForCurrentThread() is null && s_queueController == 0)
                {
                    var options = new DispatcherQueueOptions
                    {
                        dwSize = Marshal.SizeOf<DispatcherQueueOptions>(),
                        threadType = 2,     // DQTYPE_THREAD_CURRENT
                        apartmentType = 0,  // DQTAT_COM_NONE: XAML already set up COM on this thread
                    };
                    Marshal.ThrowExceptionForHR(CreateDispatcherQueueController(options, out s_queueController));
                }
                s_compositor = new Windows.UI.Composition.Compositor();
            }
            return s_compositor;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DispatcherQueueOptions
    {
        public int dwSize;
        public int threadType;
        public int apartmentType;
    }

    [LibraryImport("CoreMessaging.dll")]
    private static partial int CreateDispatcherQueueController(DispatcherQueueOptions options, out nint controller);
}
