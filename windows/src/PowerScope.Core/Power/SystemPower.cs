using System.Runtime.InteropServices;

namespace PowerScope.Core.Power;

/// <summary>GetSystemPowerStatus: the charge % and plug state exactly as the Windows battery icon shows them.</summary>
internal static partial class SystemPower
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct SYSTEM_POWER_STATUS
    {
        public byte ACLineStatus;           // 0 offline, 1 online, 255 unknown
        public byte BatteryFlag;            // 8 charging, 128 no battery, 255 unknown
        public byte BatteryLifePercent;     // 0-100, 255 unknown
        public byte SystemStatusFlag;       // 1 = Energy Saver on
        public int BatteryLifeTime;         // seconds left, -1 unknown
        public int BatteryFullLifeTime;
    }

    internal static SYSTEM_POWER_STATUS? Read() => GetSystemPowerStatus(out var status) ? status : null;

    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS status);
}
