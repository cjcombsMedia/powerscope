using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace PowerScope.Core.Power;

/// <summary>
/// The battery class driver, asked directly (IOCTL_BATTERY_QUERY_*), as Windows' own battery report
/// does. No administrator rights needed. This is where the live battery watts, voltage, capacities,
/// cycle count and (on PCs that report it) temperature come from.
/// </summary>
internal static unsafe partial class BatteryDevice
{
    private static readonly Guid BatteryClass = new("72631e54-78a4-11d0-bcf7-00aa00b7b32a");

    private const uint IOCTL_BATTERY_QUERY_TAG = 0x294040;
    private const uint IOCTL_BATTERY_QUERY_INFORMATION = 0x294044;
    private const uint IOCTL_BATTERY_QUERY_STATUS = 0x29404C;

    internal const uint BATTERY_POWER_ON_LINE = 0x1, BATTERY_DISCHARGING = 0x2, BATTERY_CHARGING = 0x4;
    private const uint BATTERY_CAPACITY_RELATIVE = 0x4000_0000;
    private const uint BATTERY_UNKNOWN_CAPACITY = 0xFFFF_FFFF;
    private const uint BATTERY_UNKNOWN_VOLTAGE = 0xFFFF_FFFF;
    private const int BATTERY_UNKNOWN_RATE = unchecked((int)0x8000_0000);

    private enum InformationLevel
    {
        BatteryInformation = 0,
        BatteryTemperature = 2,
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BATTERY_QUERY_INFORMATION
    {
        public uint BatteryTag;
        public InformationLevel InformationLevel;
        public int AtRate;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BATTERY_INFORMATION
    {
        public uint Capabilities;
        public byte Technology;
        public byte Reserved0, Reserved1, Reserved2;
        public uint Chemistry;
        public uint DesignedCapacity;
        public uint FullChargedCapacity;
        public uint DefaultAlert1;
        public uint DefaultAlert2;
        public uint CriticalBias;
        public uint CycleCount;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BATTERY_WAIT_STATUS
    {
        public uint BatteryTag;
        public uint Timeout;
        public uint PowerState;
        public uint LowCapacity;
        public uint HighCapacity;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BATTERY_STATUS
    {
        public uint PowerState;
        public uint Capacity;
        public uint Voltage;
        public int Rate;
    }

    /// <summary>What one battery reports. Capacities in mWh, rate in mW (+ charging), voltage in mV.</summary>
    internal readonly record struct Reading(
        uint PowerState, long? RemainingMWh, long? FullMWh, long? DesignMWh, int? RateMW, int? VoltageMV,
        int? CycleCount, double? TemperatureC);

    /// <summary>Open battery handles, kept while PowerScope is running and closed for sleep.</summary>
    private static List<(SafeFileHandle Handle, uint Tag)>? s_open;

    /// <summary>Reads every battery. Empty when the PC has none (a desktop).</summary>
    internal static List<Reading> ReadAll()
    {
        s_open ??= Open();
        var readings = new List<Reading>(s_open.Count);
        bool failed = false;
        foreach (var (handle, tag) in s_open)
        {
            if (Read(handle, tag) is Reading r)
            {
                readings.Add(r);
            }
            else
            {
                failed = true;
            }
        }
        if (failed)
        {
            // A battery was removed or its tag changed (it was reinserted): open afresh next time.
            Release();
        }
        return readings;
    }

    /// <summary>Closes the battery handles (before sleep, or when nothing is reading).</summary>
    internal static void Release()
    {
        if (s_open is null)
        {
            return;
        }
        foreach (var (handle, _) in s_open)
        {
            handle.Dispose();
        }
        s_open = null;
    }

    private static Reading? Read(SafeFileHandle handle, uint tag)
    {
        var query = new BATTERY_QUERY_INFORMATION { BatteryTag = tag, InformationLevel = InformationLevel.BatteryInformation };
        BATTERY_INFORMATION info;
        if (!DeviceIoControl(handle, IOCTL_BATTERY_QUERY_INFORMATION, &query, (uint)sizeof(BATTERY_QUERY_INFORMATION),
                &info, (uint)sizeof(BATTERY_INFORMATION), out _, 0))
        {
            return null;
        }
        var wait = new BATTERY_WAIT_STATUS { BatteryTag = tag };
        BATTERY_STATUS status;
        if (!DeviceIoControl(handle, IOCTL_BATTERY_QUERY_STATUS, &wait, (uint)sizeof(BATTERY_WAIT_STATUS),
                &status, (uint)sizeof(BATTERY_STATUS), out _, 0))
        {
            return null;
        }

        // Most laptops don't report a battery temperature; the call simply fails.
        double? temperature = null;
        query.InformationLevel = InformationLevel.BatteryTemperature;
        uint tenthsKelvin;
        if (DeviceIoControl(handle, IOCTL_BATTERY_QUERY_INFORMATION, &query, (uint)sizeof(BATTERY_QUERY_INFORMATION),
                &tenthsKelvin, sizeof(uint), out _, 0) && tenthsKelvin > 2000 && tenthsKelvin < 4000)
        {
            temperature = tenthsKelvin / 10.0 - 273.15;
        }

        // Relative capacities are percentages, not energy: no watts or mWh can be shown from them.
        bool relative = (info.Capabilities & BATTERY_CAPACITY_RELATIVE) != 0;
        long? Energy(uint v) => relative || v == BATTERY_UNKNOWN_CAPACITY || v == 0 ? null : v;
        return new Reading(
            status.PowerState,
            Energy(status.Capacity),
            Energy(info.FullChargedCapacity),
            Energy(info.DesignedCapacity),
            relative || status.Rate == BATTERY_UNKNOWN_RATE ? null : status.Rate,
            status.Voltage == BATTERY_UNKNOWN_VOLTAGE || status.Voltage == 0 ? null : (int)status.Voltage,
            info.CycleCount == 0 ? null : (int)info.CycleCount,
            temperature);
    }

    private static List<(SafeFileHandle, uint)> Open()
    {
        var result = new List<(SafeFileHandle, uint)>();
        Guid cls = BatteryClass;
        nint set = SetupDiGetClassDevsW(&cls, null, 0, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
        if (set == -1)
        {
            return result;
        }
        byte* buffer = stackalloc byte[DetailBufferSize];
        try
        {
            for (uint index = 0; index < 8; index++)
            {
                var iface = new SP_DEVICE_INTERFACE_DATA { cbSize = (uint)sizeof(SP_DEVICE_INTERFACE_DATA) };
                if (!SetupDiEnumDeviceInterfaces(set, 0, &cls, index, ref iface))
                {
                    break;
                }
                SetupDiGetDeviceInterfaceDetailW(set, ref iface, null, 0, out uint needed, 0);
                if (needed == 0)
                {
                    continue;
                }
                if (needed > DetailBufferSize)
                {
                    continue;
                }
                // cbSize is the fixed part: a DWORD and one WCHAR, padded to 8 on 64-bit Windows.
                *(uint*)buffer = (uint)(IntPtr.Size == 8 ? 8 : 6);
                if (!SetupDiGetDeviceInterfaceDetailW(set, ref iface, buffer, needed, out _, 0))
                {
                    continue;
                }
                string path = new((char*)(buffer + 4));
                var handle = CreateFileW(path, 0xC000_0000 /* GENERIC_READ | GENERIC_WRITE */, 0x3 /* share read|write */,
                    0, 3 /* OPEN_EXISTING */, 0x80 /* FILE_ATTRIBUTE_NORMAL */, 0);
                if (handle.IsInvalid)
                {
                    handle.Dispose();
                    continue;
                }
                uint wait = 0, tag;
                if (DeviceIoControl(handle, IOCTL_BATTERY_QUERY_TAG, &wait, sizeof(uint), &tag, sizeof(uint), out _, 0) && tag != 0)
                {
                    result.Add((handle, tag));
                }
                else
                {
                    handle.Dispose();   // an empty battery bay
                }
            }
        }
        finally
        {
            SetupDiDestroyDeviceInfoList(set);
        }
        return result;
    }

    private const int DetailBufferSize = 1024;
    private const uint DIGCF_PRESENT = 0x2, DIGCF_DEVICEINTERFACE = 0x10;

    [StructLayout(LayoutKind.Sequential)]
    private struct SP_DEVICE_INTERFACE_DATA
    {
        public uint cbSize;
        public Guid InterfaceClassGuid;
        public uint Flags;
        public nint Reserved;
    }

    [LibraryImport("setupapi.dll", SetLastError = true)]
    private static partial nint SetupDiGetClassDevsW(Guid* classGuid, char* enumerator, nint parent, uint flags);

    [LibraryImport("setupapi.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetupDiEnumDeviceInterfaces(nint set, nint devInfo, Guid* interfaceClass, uint index,
        ref SP_DEVICE_INTERFACE_DATA data);

    [LibraryImport("setupapi.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetupDiGetDeviceInterfaceDetailW(nint set, ref SP_DEVICE_INTERFACE_DATA data, void* detail,
        uint detailSize, out uint requiredSize, nint devInfo);

    [LibraryImport("setupapi.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetupDiDestroyDeviceInfoList(nint set);

    [LibraryImport("kernel32.dll", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    private static partial SafeFileHandle CreateFileW(string name, uint access, uint share, nint security, uint disposition,
        uint flags, nint template);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool DeviceIoControl(SafeFileHandle device, uint code, void* inBuffer, uint inSize,
        void* outBuffer, uint outSize, out uint returned, nint overlapped);
}
