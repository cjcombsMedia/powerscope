import AppKit
import Combine
import Darwin

/// Which apps are drawing the most power right now.
///
/// The kernel bills energy to every process (`proc_pid_rusage`, `RUSAGE_INFO_V6`, `ri_energy_nj`,
/// in nanojoules). Sampled twice, the difference over the interval is each process's power in
/// watts. Helpers are rolled up into the app they belong to: the outermost `.app` on their own path,
/// or on an ancestor's. Processes that aren't ours to read (other users, the system) are skipped.
///
/// Runs only while the card is on screen. Sampling walks a thousand processes, so it happens on a
/// utility queue with a loose timer, and stops the moment the card closes or the Mac sleeps.
@MainActor
final class EnergyMeter: ObservableObject {
    struct AppEnergy: Identifiable, Equatable {
        let id: String            // bundle path, or process name for things outside an app
        let name: String
        let watts: Double
        let cpuPercent: Double
        /// Times per second the app woke the CPU from idle, summed over its processes.
        let wakeupsPerSecond: Double
        let icon: NSImage?

        static func == (a: AppEnergy, b: AppEnergy) -> Bool {
            a.id == b.id && a.watts == b.watts && a.cpuPercent == b.cpuPercent && a.wakeupsPerSecond == b.wakeupsPerSecond
        }
    }

    static let interval: TimeInterval = 2
    static let maxRows = 5
    /// Rows below this are noise; the list shows at most `maxRows` above it.
    nonisolated static let minWatts = 0.02

    @Published private(set) var top: [AppEnergy] = []
    /// Everything the kernel billed to readable processes over the last interval.
    @Published private(set) var totalWatts: Double?

    private let queue = DispatchQueue(label: "com.cjcombs.powerscope.energy", qos: .utility)
    private let sampler = EnergySampler()
    private var timer: DispatchSourceTimer?
    private var icons: [String: NSImage] = [:]

    func start() {
        guard timer == nil else { return }
        sampler.reset()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.interval, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self, sampler] in
            guard let result = sampler.sample() else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.publish(result) } }
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        top = []
        totalWatts = nil
    }

    private func publish(_ result: EnergySampler.Result) {
        totalWatts = result.totalWatts
        top = result.rows.prefix(Self.maxRows).map { row in
            AppEnergy(id: row.key, name: row.name, watts: row.watts, cpuPercent: row.cpuPercent,
                      wakeupsPerSecond: row.wakeupsPerSecond, icon: icon(for: row))
        }
    }

    private func icon(for row: EnergySampler.Row) -> NSImage? {
        guard let path = row.bundlePath else { return nil }
        if let cached = icons[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 16, height: 16)
        if icons.count > 64 { icons.removeAll() }
        icons[path] = image
        return image
    }
}

/// The part that touches libproc. Not main-actor: it runs on the meter's queue.
final class EnergySampler: @unchecked Sendable {
    struct Row {
        let key: String
        let name: String
        let bundlePath: String?
        let watts: Double
        let cpuPercent: Double
        let wakeupsPerSecond: Double
    }

    struct Result {
        let rows: [Row]
        let totalWatts: Double
    }

    private struct Reading {
        let energy: UInt64
        let cpu: UInt64
        let wakeups: UInt64
    }

    private var last: [pid_t: Reading] = [:]
    private var lastTime: UInt64 = 0
    /// Exponential smoothing per app, so the order doesn't flicker between samples.
    private var smoothed: [String: (watts: Double, cpu: Double, wakeups: Double)] = [:]
    private var owners: [pid_t: (key: String, name: String, bundle: String?)] = [:]
    private let lock = NSLock()

    func reset() {
        lock.lock(); defer { lock.unlock() }
        last = [:]
        lastTime = 0
        smoothed = [:]
        owners = [:]
    }

    /// One pass over every process. Nil until there are two samples to difference.
    func sample() -> Result? {
        lock.lock(); defer { lock.unlock() }
        var count = proc_listallpids(nil, 0)
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let now = mach_continuous_time()
        var current: [pid_t: Reading] = [:]
        current.reserveCapacity(Int(count))
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var info = rusage_info_v6()
            let rc = withUnsafeMutablePointer(to: &info) { p -> Int32 in
                p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            guard rc == 0 else { continue }
            current[pid] = Reading(energy: info.ri_energy_nj, cpu: info.ri_user_time + info.ri_system_time,
                                   wakeups: info.ri_pkg_idle_wkups + info.ri_interrupt_wkups)
        }
        defer { last = current; lastTime = now }
        guard lastTime > 0 else { return nil }
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        let ticksToNs = Double(base.numer) / Double(base.denom)
        let seconds = Double(now - lastTime) * ticksToNs / 1e9
        guard seconds > 0.2 else { return nil }

        var perApp: [String: (name: String, bundle: String?, watts: Double, cpu: Double, wakeups: Double)] = [:]
        var total = 0.0
        for (pid, reading) in current {
            guard let before = last[pid], reading.energy >= before.energy else { continue }
            let watts = Double(reading.energy - before.energy) / 1e9 / seconds
            // ri_user_time and ri_system_time are Mach time units, not nanoseconds (41.67 ns on Apple silicon).
            let cpu = Double(reading.cpu &- before.cpu) * ticksToNs / 1e9 / seconds * 100
            let wakeups = Double(reading.wakeups &- before.wakeups) / seconds
            total += watts
            guard watts > 0 || cpu > 0 else { continue }
            let owner = owners[pid] ?? resolveOwner(pid)
            owners[pid] = owner
            var entry = perApp[owner.key] ?? (owner.name, owner.bundle, 0, 0, 0)
            entry.watts += watts
            entry.cpu += cpu
            entry.wakeups += wakeups
            perApp[owner.key] = entry
        }
        owners = owners.filter { current[$0.key] != nil }

        var next: [String: (watts: Double, cpu: Double, wakeups: Double)] = [:]
        for (key, entry) in perApp {
            let old = smoothed[key]
            next[key] = (old.map { $0.watts * 0.5 + entry.watts * 0.5 } ?? entry.watts,
                         old.map { $0.cpu * 0.5 + entry.cpu * 0.5 } ?? entry.cpu,
                         old.map { $0.wakeups * 0.5 + entry.wakeups * 0.5 } ?? entry.wakeups)
        }
        smoothed = next
        let rows = perApp.map { key, entry in
            Row(key: key, name: entry.name, bundlePath: entry.bundle, watts: next[key]!.watts, cpuPercent: next[key]!.cpu,
                wakeupsPerSecond: next[key]!.wakeups)
        }
        .filter { $0.watts >= EnergyMeter.minWatts }
        .sorted { $0.watts > $1.watts }
        return Result(rows: rows, totalWatts: total)
    }

    // MARK: Attribution

    /// The app a process belongs to: the outermost `.app` on its path, else on an ancestor's path
    /// (helpers that live outside their app's bundle), else its own name.
    private func resolveOwner(_ pid: pid_t) -> (key: String, name: String, bundle: String?) {
        var current = pid
        for _ in 0..<6 {
            if let bundle = Self.outermostApp(in: Self.path(of: current)) {
                return (bundle, FileManager.default.displayName(atPath: bundle), bundle)
            }
            let parent = Self.parent(of: current)
            guard parent > 1 else { break }
            current = parent
        }
        let name = Self.name(of: pid)
        return ("proc:\(name)", Self.readable(name), nil)
    }

    /// System helpers come as reverse-DNS names ("com.apple.WebKit.WebContent"). Show the last part,
    /// with the few common ones spelled out.
    private static func readable(_ name: String) -> String {
        switch name {
        case "com.apple.WebKit.WebContent": return "Web content (WebKit)"
        case "com.apple.WebKit.Networking": return "Web networking (WebKit)"
        case "com.apple.WebKit.GPU": return "Web graphics (WebKit)"
        default:
            guard name.hasPrefix("com."), let last = name.split(separator: ".").last, last.count > 2 else { return name }
            return String(last)
        }
    }

    private static func outermostApp(in path: String?) -> String? {
        guard let path, let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)   // PROC_PIDPATHINFO_MAXSIZE, a macro Swift does not import
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 1024)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return "pid \(pid)" }
        return String(cString: buffer)
    }

    private static func parent(of pid: pid_t) -> pid_t {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return 0 }
        return pid_t(info.pbi_ppid)
    }
}
