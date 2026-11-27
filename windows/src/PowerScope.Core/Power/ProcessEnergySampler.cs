using System.Diagnostics;
using System.Runtime.InteropServices;

namespace PowerScope.Core.Power;

/// <summary>
/// Which apps are drawing the most power right now, the counterpart of the Mac app's EnergySampler.
///
/// macOS bills energy to each process in the kernel; Windows doesn't publish a per-process figure to
/// apps. What it does publish is the processor package's power (the Energy Meter) and each process's
/// CPU time (one NtQuerySystemInformation call, no handles opened). Over each interval PowerScope splits
/// the package's watts by CPU time: an app that used 30% of all the processor time, idle included, gets
/// 30% of the package's watts. The idle share stays unassigned, as the Mac's list doesn't account for
/// the whole machine either. Processes are rolled up into the app they belong to: by executable, with
/// WebView2 and other shared helpers counted for the app that started them.
/// </summary>
public sealed unsafe partial class ProcessEnergySampler
{
    public readonly record struct Row(string Key, string Name, string? ExePath, double Watts, double CpuPercent);

    public readonly record struct Result(IReadOnlyList<Row> Rows, double? TotalWatts, double PackageWatts);

    /// <summary>Rows below this are noise.</summary>
    public const double MinWatts = 0.02;

    private readonly Lock _lock = new();
    private Dictionary<long, long> _lastTimes = [];
    private long _lastStamp;
    private Dictionary<string, (double Watts, double Cpu)> _smoothed = [];
    private readonly Dictionary<long, (string Key, string Name, string? Exe)> _owners = [];
    private readonly Dictionary<string, string> _descriptions = new(StringComparer.OrdinalIgnoreCase);

    public void Reset()
    {
        lock (_lock)
        {
            _lastTimes = [];
            _lastStamp = 0;
            _smoothed = [];
            _owners.Clear();
        }
    }

    /// <summary>One pass over every process. Null until there are two samples to difference.</summary>
    public Result? Sample(double? packageWatts)
    {
        lock (_lock)
        {
            var processes = Snapshot();
            long stamp = Stopwatch.GetTimestamp();
            var times = new Dictionary<long, long>(processes.Count);
            foreach (var p in processes)
            {
                times[p.Pid] = p.CpuTime;
            }
            var lastTimes = _lastTimes;
            long lastStamp = _lastStamp;
            _lastTimes = times;
            _lastStamp = stamp;
            if (lastStamp == 0)
            {
                return null;
            }
            double seconds = Stopwatch.GetElapsedTime(lastStamp, stamp).TotalSeconds;
            if (seconds < 0.2)
            {
                return null;
            }

            // All the processor time in the interval, idle included (the Idle process is pid 0).
            double allTime = 0;
            var deltas = new List<(ProcessInfo P, long Delta)>(processes.Count);
            foreach (var p in processes)
            {
                if (lastTimes.TryGetValue(p.Pid, out long before) && p.CpuTime >= before)
                {
                    long delta = p.CpuTime - before;
                    allTime += delta;
                    if (p.Pid != 0 && delta > 0)
                    {
                        deltas.Add((p, delta));
                    }
                }
            }
            if (allTime <= 0)
            {
                return null;
            }

            double package = packageWatts ?? 0;
            var parents = processes.ToDictionary(p => p.Pid, p => p);
            var perApp = new Dictionary<string, (string Name, string? Exe, double Watts, double Cpu)>();
            foreach (var (p, delta) in deltas)
            {
                double share = delta / allTime;
                var owner = _owners.TryGetValue(p.Pid, out var known) ? known : Resolve(p, parents);
                _owners[p.Pid] = owner;
                var entry = perApp.TryGetValue(owner.Key, out var e) ? e : (owner.Name, owner.Exe, 0.0, 0.0);
                entry.Item3 += share * package;
                entry.Item4 += delta / 1e7 / seconds * 100;   // CPU time is in 100 ns units
                perApp[owner.Key] = entry;
            }
            foreach (long pid in _owners.Keys.Where(pid => !times.ContainsKey(pid)).ToList())
            {
                _owners.Remove(pid);
            }

            var next = new Dictionary<string, (double Watts, double Cpu)>();
            foreach (var (key, entry) in perApp)
            {
                next[key] = _smoothed.TryGetValue(key, out var old)
                    ? (old.Watts * 0.5 + entry.Watts * 0.5, old.Cpu * 0.5 + entry.Cpu * 0.5)
                    : (entry.Watts, entry.Cpu);
            }
            _smoothed = next;

            var rows = perApp
                .Select(kv => new Row(kv.Key, kv.Value.Name, kv.Value.Exe, next[kv.Key].Watts, next[kv.Key].Cpu))
                .Where(r => packageWatts is null ? r.CpuPercent >= 0.5 : r.Watts >= MinWatts)
                .OrderByDescending(r => packageWatts is null ? r.CpuPercent : r.Watts)
                .ToList();
            double busy = deltas.Sum(d => d.Delta) / allTime;
            return new Result(rows, packageWatts is null ? null : busy * package, package);
        }
    }

    // MARK: Attribution

    /// <summary>Helpers that run on behalf of another app; their time goes to the app that started them.</summary>
    private static readonly HashSet<string> SharedHelpers = new(StringComparer.OrdinalIgnoreCase)
    {
        "msedgewebview2.exe", "conhost.exe", "OpenConsole.exe", "dllhost.exe",
    };

    private (string Key, string Name, string? Exe) Resolve(ProcessInfo p, Dictionary<long, ProcessInfo> all)
    {
        var current = p;
        for (int depth = 0; depth < 6 && SharedHelpers.Contains(current.ImageName); depth++)
        {
            if (!all.TryGetValue(current.ParentPid, out var parent) || parent.Pid == current.Pid || parent.Pid <= 4)
            {
                break;
            }
            current = parent;
        }
        string? exe = ImagePath(current.Pid);
        if (exe is not null)
        {
            return (exe.ToUpperInvariant(), Describe(exe), exe);
        }
        string name = current.Pid == 4 ? "System" : current.ImageName.Length == 0 ? $"pid {current.Pid}" : current.ImageName;
        return ("proc:" + name.ToUpperInvariant(), Readable(name), null);
    }

    /// <summary>The app's own name for itself ("Microsoft Edge"), else the executable's name.</summary>
    private string Describe(string exe)
    {
        if (_descriptions.TryGetValue(exe, out string? cached))
        {
            return cached;
        }
        string name = Path.GetFileNameWithoutExtension(exe);
        try
        {
            var info = FileVersionInfo.GetVersionInfo(exe);
            if (!string.IsNullOrWhiteSpace(info.FileDescription) && info.FileDescription.Length <= 40)
            {
                name = info.FileDescription.Trim();
            }
            else if (!string.IsNullOrWhiteSpace(info.ProductName) && info.ProductName.Length <= 40)
            {
                name = info.ProductName.Trim();
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
        {
            // keep the file name
        }
        if (_descriptions.Count > 256)
        {
            _descriptions.Clear();
        }
        _descriptions[exe] = name;
        return name;
    }

    /// <summary>Processes PowerScope can't open (other users', protected ones) keep their image name.</summary>
    private static string Readable(string image) => image switch
    {
        "svchost.exe" => "Service Host",
        "dwm.exe" => "Desktop Window Manager",
        "csrss.exe" => "Client Server Runtime",
        "MsMpEng.exe" => "Microsoft Defender",
        "audiodg.exe" => "Windows Audio",
        "Registry" => "Registry",
        "Memory Compression" => "Memory Compression",
        _ => image.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? image[..^4] : image,
    };

    private static string? ImagePath(long pid)
    {
        nint process = OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, 0, (uint)pid);
        if (process == 0)
        {
            return null;
        }
        try
        {
            char* buffer = stackalloc char[1024];
            uint size = 1024;
            return QueryFullProcessImageNameW(process, 0, buffer, ref size) ? new string(buffer, 0, (int)size) : null;
        }
        finally
        {
            CloseHandle(process);
        }
    }

    // MARK: Process list

    private readonly record struct ProcessInfo(long Pid, long ParentPid, string ImageName, long CpuTime);

    private byte[] _buffer = new byte[512 * 1024];

    private List<ProcessInfo> Snapshot()
    {
        var list = new List<ProcessInfo>(512);
        while (true)
        {
            fixed (byte* p = _buffer)
            {
                int status = NtQuerySystemInformation(5 /* SystemProcessInformation */, p, (uint)_buffer.Length, out uint needed);
                if (status == unchecked((int)0xC0000004)) // STATUS_INFO_LENGTH_MISMATCH
                {
                    _buffer = new byte[Math.Max(needed + 64 * 1024, _buffer.Length * 2)];
                    continue;
                }
                if (status != 0)
                {
                    return list;
                }
                byte* entry = p;
                while (true)
                {
                    var info = (SYSTEM_PROCESS_INFORMATION*)entry;
                    string name = info->ImageName.Buffer == null ? "" : new string(info->ImageName.Buffer, 0, info->ImageName.Length / 2);
                    list.Add(new ProcessInfo((long)info->UniqueProcessId, (long)info->InheritedFromUniqueProcessId, name,
                        info->KernelTime + info->UserTime));
                    if (info->NextEntryOffset == 0)
                    {
                        break;
                    }
                    entry += info->NextEntryOffset;
                }
                return list;
            }
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct UNICODE_STRING
    {
        public ushort Length;
        public ushort MaximumLength;
        public char* Buffer;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct SYSTEM_PROCESS_INFORMATION
    {
        public uint NextEntryOffset;
        public uint NumberOfThreads;
        public long WorkingSetPrivateSize;
        public uint HardFaultCount;
        public uint NumberOfThreadsHighWatermark;
        public ulong CycleTime;
        public long CreateTime;
        public long UserTime;
        public long KernelTime;
        public UNICODE_STRING ImageName;
        public int BasePriority;
        public nint UniqueProcessId;
        public nint InheritedFromUniqueProcessId;
    }

    [LibraryImport("ntdll.dll")]
    private static partial int NtQuerySystemInformation(int infoClass, void* buffer, uint length, out uint returnLength);

    [LibraryImport("kernel32.dll")]
    private static partial nint OpenProcess(uint access, int inherit, uint pid);

    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool QueryFullProcessImageNameW(nint process, uint flags, char* name, ref uint size);

    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool CloseHandle(nint handle);
}
