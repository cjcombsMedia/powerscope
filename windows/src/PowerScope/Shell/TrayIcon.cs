using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace PowerScope.Shell;

/// <summary>What Windows told the tray window.</summary>
internal enum SystemEvent
{
    WillSleep,
    DidWake,
    ScreensOff,
    ScreensOn,
    SessionInactive,
    SessionActive,
    /// <summary>Plugged in or unplugged.</summary>
    PowerSourceChanged,
    /// <summary>Charge %, charging state or battery status changed.</summary>
    BatteryChanged,
    /// <summary>Energy Saver turned on or off.</summary>
    LoadChanged,
    /// <summary>Light/dark, display scale or the taskbar changed: redraw the icon.</summary>
    AppearanceChanged,
}

/// <summary>
/// CJ's PowerScope in the notification area, the Windows counterpart of the Mac's status item. A hidden
/// window receives the icon's clicks, a second launch's request (WM_COPYDATA) and every power, display and
/// session notice PowerCoordinator acts on. Nothing here polls: everything starts from a Windows message.
/// </summary>
internal sealed unsafe class TrayIcon : IDisposable
{
    public const string WindowClassName = "PowerScope.TrayWindow";
    public const nint CopyDataOpen = 0x5053_0001;   // "PS" + 1
    private const uint CallbackMessage = Native.WM_APP + 1;
    private const uint IconId = 1;

    private static readonly Guid AcDcPowerSource = new("5d3e9a59-e9d5-4b00-a6bd-ff34ff516548");
    private static readonly Guid BatteryPercentage = new("a7ad8041-b45a-4cae-87a3-eecbb468a9e1");
    private static readonly Guid ConsoleDisplayState = new("6fe69556-704a-47a0-8f24-c28d936fda47");
    private static readonly Guid PowerSavingStatus = new("e00958c0-c213-4ace-ac77-fecced2eeea5");
    private static readonly Guid EnergySaverStatus = new("550e8400-e29b-41d4-a716-446655440000");

    private static TrayIcon? s_instance;
    private static ushort s_classAtom;

    private readonly nint _hwnd;
    private readonly uint _taskbarCreated;
    private readonly List<nint> _powerNotifications = [];
    private nint _icon;
    private bool _added;
    private string _tip = CardBrand;

    private const string CardBrand = "CJ's PowerScope";

    public TrayIcon()
    {
        s_instance = this;
        nint module = Native.GetModuleHandle(null);
        if (s_classAtom == 0)
        {
            fixed (char* className = WindowClassName)
            {
                var wc = new Native.WNDCLASSEXW
                {
                    cbSize = (uint)sizeof(Native.WNDCLASSEXW),
                    lpfnWndProc = &WndProc,
                    hInstance = module,
                    lpszClassName = className,
                };
                s_classAtom = Native.RegisterClassEx(in wc);
            }
        }

        // A real (never shown) top-level window, not a message-only one: only top-level windows hear the
        // TaskbarCreated broadcast (Explorer restarted) and the power and session notices.
        _hwnd = Native.CreateWindowEx(0x0000_0080 /* WS_EX_TOOLWINDOW */, WindowClassName, CardBrand, 0, 0, 0, 0, 0, 0, 0, module, 0);
        _taskbarCreated = Native.RegisterWindowMessage("TaskbarCreated");
        Native.ChangeWindowMessageFilterEx(_hwnd, Native.WM_COPYDATA, Native.MSGFLT_ALLOW, 0);
        Native.ChangeWindowMessageFilterEx(_hwnd, _taskbarCreated, Native.MSGFLT_ALLOW, 0);

        foreach (var setting in new[] { AcDcPowerSource, BatteryPercentage, ConsoleDisplayState, PowerSavingStatus, EnergySaverStatus })
        {
            nint handle = Native.RegisterPowerSettingNotification(_hwnd, in setting, 0 /* DEVICE_NOTIFY_WINDOW_HANDLE */);
            if (handle != 0)
            {
                _powerNotifications.Add(handle);
            }
        }
        Native.WTSRegisterSessionNotification(_hwnd, 0 /* NOTIFY_FOR_THIS_SESSION */);
    }

    public nint Handle => _hwnd;

    /// <summary>Left click. True when Shift is held (slow-motion genie, like the Dock).</summary>
    public event Action<bool>? Clicked;
    public event Action? RightClicked;
    /// <summary>A second launch asked to open the card.</summary>
    /// <summary>A second launch asked for the card, with the place to open it beside (--anchor) when it gave one.</summary>
    public event Action<Native.RECT?>? OpenRequested;
    /// <summary>The installer asked this copy to quit before replacing it.</summary>
    public event Action? QuitRequested;
    public event Action<SystemEvent>? SystemEventReceived;

    /// <summary>Replaces the icon. The tray takes a copy; the caller keeps ownership of <paramref name="icon"/>.</summary>
    public void SetIcon(nint icon, string tooltip)
    {
        _icon = icon;
        _tip = tooltip;
        if (!_added)
        {
            Add();
            return;
        }
        var data = NewData();
        data.uFlags = Native.NIF_ICON | Native.NIF_TIP | Native.NIF_SHOWTIP;
        data.hIcon = icon;
        SetTip(ref data, tooltip);
        Native.Shell_NotifyIcon(Native.NIM_MODIFY, in data);
    }

    private void Add()
    {
        if (_icon == 0)
        {
            return;
        }
        var data = NewData();
        data.uFlags = Native.NIF_MESSAGE | Native.NIF_ICON | Native.NIF_TIP | Native.NIF_SHOWTIP;
        data.uCallbackMessage = CallbackMessage;
        data.hIcon = _icon;
        SetTip(ref data, _tip);
        _added = Native.Shell_NotifyIcon(Native.NIM_ADD, in data);
        data.uVersion = Native.NOTIFYICON_VERSION_4;
        Native.Shell_NotifyIcon(Native.NIM_SETVERSION, in data);
    }

    private Native.NOTIFYICONDATAW NewData() => new()
    {
        cbSize = (uint)sizeof(Native.NOTIFYICONDATAW),
        hWnd = _hwnd,
        uID = IconId,
    };

    private static void SetTip(ref Native.NOTIFYICONDATAW data, string text)
    {
        var span = MemoryMarshal.CreateSpan(ref data.szTip[0], 128);
        span.Clear();
        text.AsSpan(0, Math.Min(text.Length, 127)).CopyTo(span);
    }

    /// <summary>The icon's rectangle on screen in physical pixels, or null when it's tucked in the overflow.</summary>
    public Native.RECT? IconRect()
    {
        var id = new Native.NOTIFYICONIDENTIFIER { cbSize = (uint)sizeof(Native.NOTIFYICONIDENTIFIER), hWnd = _hwnd, uID = IconId };
        return Native.Shell_NotifyIconGetRect(in id, out var rect) == 0 && rect.Width > 0 ? rect : null;
    }

    /// <summary>A right-click menu at the pointer. Returns the chosen item's id, or 0.</summary>
    public uint ShowMenu((uint Id, string? Text, bool Checked, bool Default)[] items)
    {
        nint menu = Native.CreatePopupMenu();
        foreach (var (id, text, isChecked, isDefault) in items)
        {
            if (text is null)
            {
                Native.AppendMenu(menu, Native.MF_SEPARATOR, 0, null);
                continue;
            }
            Native.AppendMenu(menu, Native.MF_STRING | (isChecked ? Native.MF_CHECKED : 0), id, text);
            if (isDefault)
            {
                Native.SetMenuDefaultItem(menu, id, 0);
            }
        }
        Native.GetCursorPos(out var point);
        // The menu must belong to a foreground window, or it won't close when you click elsewhere.
        Native.SetForegroundWindow(_hwnd);
        uint command = Native.TrackPopupMenuEx(menu, Native.TPM_RIGHTBUTTON | Native.TPM_RETURNCMD | Native.TPM_BOTTOMALIGN,
            point.X, point.Y, _hwnd, 0);
        Native.DestroyMenu(menu);
        return command;
    }

    public void Remove()
    {
        if (_added)
        {
            var data = NewData();
            Native.Shell_NotifyIcon(Native.NIM_DELETE, in data);
            _added = false;
        }
    }

    private void Raise(SystemEvent e) => SystemEventReceived?.Invoke(e);

    private nint OnMessage(uint msg, nint wParam, nint lParam)
    {
        if (msg == CallbackMessage)
        {
            switch ((uint)(lParam & 0xFFFF))
            {
                case Native.NIN_SELECT:
                case Native.NIN_KEYSELECT:
                    bool shift = (Native.GetKeyState(Native.VK_SHIFT) & 0x8000) != 0;
                    Clicked?.Invoke(shift);
                    break;
                case Native.WM_CONTEXTMENU:
                    RightClicked?.Invoke();
                    break;
            }
            return 0;
        }
        if (msg == _taskbarCreated && _taskbarCreated != 0)
        {
            // Explorer restarted: put the icon back.
            _added = false;
            Add();
            Raise(SystemEvent.AppearanceChanged);
            return 0;
        }
        switch (msg)
        {
            case Native.WM_COPYDATA:
                var copy = (Native.COPYDATASTRUCT*)lParam;
                if (copy->dwData == CopyDataOpen)
                {
                    Native.RECT? anchor = copy->cbData == sizeof(Native.RECT) && copy->lpData != null ? *(Native.RECT*)copy->lpData : null;
                    OpenRequested?.Invoke(anchor);
                    return 1;
                }
                if (copy->dwData == CopyDataOpen + 1)
                {
                    QuitRequested?.Invoke();
                    return 1;
                }
                return 0;
            case Native.WM_POWERBROADCAST:
                switch ((uint)wParam)
                {
                    case Native.PBT_APMSUSPEND:
                        Raise(SystemEvent.WillSleep);
                        break;
                    case Native.PBT_APMRESUMEAUTOMATIC:
                    case Native.PBT_APMRESUMESUSPEND:
                        Raise(SystemEvent.DidWake);
                        break;
                    case Native.PBT_APMPOWERSTATUSCHANGE:
                        Raise(SystemEvent.BatteryChanged);
                        break;
                    case Native.PBT_POWERSETTINGCHANGE:
                        PowerSetting((Native.POWERBROADCAST_SETTING*)lParam);
                        break;
                }
                return 1;
            case Native.WM_WTSSESSION_CHANGE:
                switch ((int)wParam)
                {
                    case 1: // WTS_CONSOLE_CONNECT
                    case 8: // WTS_SESSION_UNLOCK
                        Raise(SystemEvent.SessionActive);
                        break;
                    case 2: // WTS_CONSOLE_DISCONNECT
                    case 7: // WTS_SESSION_LOCK
                        Raise(SystemEvent.SessionInactive);
                        break;
                }
                return 0;
            case Native.WM_SETTINGCHANGE:
            case Native.WM_DISPLAYCHANGE:
            case Native.WM_DPICHANGED:
                Raise(SystemEvent.AppearanceChanged);
                break;
        }
        return Native.DefWindowProc(_hwnd, msg, wParam, lParam);
    }

    private void PowerSetting(Native.POWERBROADCAST_SETTING* setting)
    {
        var guid = setting->PowerSetting;
        if (guid == AcDcPowerSource)
        {
            Raise(SystemEvent.PowerSourceChanged);
        }
        else if (guid == BatteryPercentage)
        {
            Raise(SystemEvent.BatteryChanged);
        }
        else if (guid == ConsoleDisplayState)
        {
            // 0 = off, 1 = on, 2 = dimmed (still visible).
            Raise(setting->DataLength >= 4 && *(uint*)&setting->Data == 0 ? SystemEvent.ScreensOff : SystemEvent.ScreensOn);
        }
        else if (guid == PowerSavingStatus || guid == EnergySaverStatus)
        {
            Raise(SystemEvent.LoadChanged);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static nint WndProc(nint hwnd, uint msg, nint wParam, nint lParam)
    {
        var instance = s_instance;
        if (instance is null || instance._hwnd != hwnd)
        {
            return Native.DefWindowProc(hwnd, msg, wParam, lParam);
        }
        try
        {
            return instance.OnMessage(msg, wParam, lParam);
        }
        catch (Exception ex) when (ex is not OutOfMemoryException)
        {
            // An exception must never cross back into Windows' message dispatch.
            Log.Write($"tray message {msg:X}: {ex}");
            return 0;
        }
    }

    public void Dispose()
    {
        Remove();
        foreach (nint handle in _powerNotifications)
        {
            Native.UnregisterPowerSettingNotification(handle);
        }
        _powerNotifications.Clear();
        Native.WTSUnRegisterSessionNotification(_hwnd);
        if (_hwnd != 0)
        {
            Native.DestroyWindow(_hwnd);
        }
        s_instance = null;
    }
}
