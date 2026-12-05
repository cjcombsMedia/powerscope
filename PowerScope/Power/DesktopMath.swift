import Foundation

/// Where a desktop Mac's watts go, from the numbers PowerScope can measure: the whole Mac (SMC),
/// what the kernel billed to your apps, the GPU's own counter, and what the Mac sends out over
/// USB-C. "Rest of the Mac" is what's left: system processes PowerScope can't read, memory,
/// storage, the fan, the ports' own circuits and the power supply's losses inside the case.
///
/// The parts never add up to more than the total. If the measured parts overshoot it (the
/// sensors refresh at slightly different moments), they're scaled down to fit and "rest" is zero.
struct PowerBreakdown: Equatable {
    enum Kind: String, CaseIterable { case apps, gpu, devices, rest }

    struct Part: Equatable, Identifiable {
        let kind: Kind
        let watts: Double
        var id: Kind { kind }
    }

    let total: Double
    /// In display order. Parts with no reading are left out; zero-watt parts are kept.
    let parts: [Part]

    init?(total: Double?, apps: Double?, gpu: Double?, devices: Double) {
        guard let total, total > 0 else { return nil }
        self.total = total
        var measured: [(Kind, Double)] = []
        if let apps { measured.append((.apps, max(0, apps))) }
        if let gpu { measured.append((.gpu, max(0, gpu))) }
        if devices > 0 { measured.append((.devices, devices)) }
        let sum = measured.reduce(0) { $0 + $1.1 }
        let scale = sum > total ? total / sum : 1
        var parts = measured.map { Part(kind: $0.0, watts: $0.1 * scale) }
        parts.append(Part(kind: .rest, watts: max(0, total - sum * scale)))
        self.parts = parts
    }

    func fraction(of part: Part) -> Double { total > 0 ? part.watts / total : 0 }
}

/// What the Mac's present draw would cost if it ran like this around the clock. A projection,
/// and the card says so: a desktop that sleeps at night uses less.
struct EnergyCost: Equatable {
    /// US residential average, 18.11¢/kWh for January–May 2026 (EIA, Monthly Energy Review, August 2026).
    static let defaultPricePerKWh = 0.18
    static let daysPerMonth = 365.25 / 12

    let averageW: Double
    let pricePerKWh: Double

    var kWhPerDay: Double { averageW * 24 / 1000 }
    var kWhPerMonth: Double { kWhPerDay * Self.daysPerMonth }
    var costPerMonth: Double { kWhPerMonth * pricePerKWh }
    var costPerYear: Double { kWhPerDay * 365.25 * pricePerKWh }

    /// Average of the Mac's draw over the history, weighted by how long each reading stood
    /// (polls are uneven: 10 s with the card closed, 1–10 s open). Nil with fewer than two readings.
    static func averageWatts(_ history: [PowerSample]) -> Double? {
        let points = history.compactMap { s in s.systemLoadW.map { (s.date, $0) } }
        guard points.count >= 2 else { return nil }
        var energy = 0.0, time = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let dt = b.0.timeIntervalSince(a.0)
            guard dt > 0 else { continue }
            energy += (a.1 + b.1) / 2 * dt
            time += dt
        }
        return time > 0 ? energy / time : nil
    }
}

/// Busy share of all cores between two `host_processor_info` readings.
enum CPULoadMath {
    /// Per core: (user, system, idle, nice) ticks. Nil when the core count changed or no time passed.
    static func load(previous: [[UInt32]], current: [[UInt32]]) -> Double? {
        guard previous.count == current.count, !current.isEmpty else { return nil }
        var busy: UInt64 = 0, total: UInt64 = 0
        for (a, b) in zip(previous, current) where a.count >= 4 && b.count >= 4 {
            // Ticks are 32-bit counters; wrapping subtraction handles a rollover.
            let user = UInt64(b[0] &- a[0]), system = UInt64(b[1] &- a[1])
            let idle = UInt64(b[2] &- a[2]), nice = UInt64(b[3] &- a[3])
            busy += user + system + nice
            total += user + system + idle + nice
        }
        guard total > 0 else { return nil }
        return min(100, Double(busy) / Double(total) * 100)
    }
}
