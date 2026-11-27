using System.Runtime.InteropServices;

namespace PowerScope.Core.Power;

/// <summary>
/// The processor package's power, from Windows' Energy Meter performance counters (the Energy Metering
/// Interface over the CPU's RAPL registers). Intel and AMD laptops publish "RAPL_Package0_PKG"; PCs
/// without an energy meter simply have no such counter, and PowerScope leaves the value empty.
/// It's the CPU package alone (cores, cache, integrated graphics), not the whole PC.
/// </summary>
internal static unsafe partial class PackageEnergyMeter
{
    private const string CounterPath = @"\Energy Meter(*)\Power";
    private static nint s_query;
    private static nint s_counter;
    private static bool s_unavailable;

    /// <summary>Watts drawn by the processor package(s) right now, or null if this PC has no energy meter.</summary>
    internal static double? ReadWatts()
    {
        if (s_unavailable)
        {
            return null;
        }
        if (s_query == 0 && !Open())
        {
            s_unavailable = true;
            return null;
        }
        if (PdhCollectQueryData(s_query) != 0)
        {
            return null;
        }
        uint size = 0, count = 0;
        int status = PdhGetFormattedCounterArrayW(s_counter, PDH_FMT_DOUBLE, ref size, ref count, null);
        if (status != PDH_MORE_DATA || size == 0)
        {
            return null;
        }
        byte* buffer = stackalloc byte[(int)size];
        if (PdhGetFormattedCounterArrayW(s_counter, PDH_FMT_DOUBLE, ref size, ref count, (PDH_FMT_COUNTERVALUE_ITEM_W*)buffer) != 0)
        {
            return null;
        }
        var items = (PDH_FMT_COUNTERVALUE_ITEM_W*)buffer;
        double total = 0;
        bool any = false;
        for (int i = 0; i < count; i++)
        {
            string name = new(items[i].szName);
            // One "…_PKG" instance per processor package; the per-core instances are already inside it.
            if (name.EndsWith("_PKG", StringComparison.OrdinalIgnoreCase) && items[i].FmtValue.CStatus == 0)
            {
                total += items[i].FmtValue.doubleValue / 1000.0;   // the counter is in milliwatts
                any = true;
            }
        }
        return any ? total : null;
    }

    /// <summary>Closes the counter query (sleep, screens off).</summary>
    internal static void Release()
    {
        if (s_query != 0)
        {
            _ = PdhCloseQuery(s_query);
            s_query = 0;
            s_counter = 0;
        }
    }

    private static bool Open()
    {
        if (PdhOpenQueryW(null, 0, out s_query) != 0)
        {
            s_query = 0;
            return false;
        }
        if (PdhAddEnglishCounterW(s_query, CounterPath, 0, out s_counter) != 0)
        {
            Release();
            return false;
        }
        return true;
    }

    private const uint PDH_FMT_DOUBLE = 0x200;
    private const int PDH_MORE_DATA = unchecked((int)0x800007D2);

    [StructLayout(LayoutKind.Sequential)]
    private struct PDH_FMT_COUNTERVALUE
    {
        public uint CStatus;
        public double doubleValue;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PDH_FMT_COUNTERVALUE_ITEM_W
    {
        public char* szName;
        public PDH_FMT_COUNTERVALUE FmtValue;
    }

    [LibraryImport("pdh.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int PdhOpenQueryW(string? dataSource, nint userData, out nint query);

    [LibraryImport("pdh.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int PdhAddEnglishCounterW(nint query, string path, nint userData, out nint counter);

    [LibraryImport("pdh.dll")]
    private static partial int PdhCollectQueryData(nint query);

    [LibraryImport("pdh.dll")]
    private static partial int PdhGetFormattedCounterArrayW(nint counter, uint format, ref uint bufferSize, ref uint itemCount,
        PDH_FMT_COUNTERVALUE_ITEM_W* items);

    [LibraryImport("pdh.dll")]
    private static partial int PdhCloseQuery(nint query);
}
