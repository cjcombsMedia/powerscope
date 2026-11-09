import Foundation

/// How long the battery lasts before it's nearly flat, from what the Mac is drawing right now.
///
/// Energy left above the floor is the battery's remaining charge (full capacity × percent, in mAh)
/// at its present voltage. On battery the draw is what the battery is supplying; on the adapter it
/// is what the Mac is using, which is what the battery would supply if the cable came out. Both
/// come from the live sensors, so the estimate moves within a few seconds of an app opening or
/// closing, and each app's share says how many minutes closing it would give back.
struct BatteryRuntime {
    static let lowPercent = 5.0

    let onBattery: Bool
    /// Watt-hours left above the floor.
    let remainingWh: Double
    /// Watts the battery supplies now, or would if unplugged.
    let drawW: Double

    init?(_ r: PowerSnapshot) {
        guard r.hasBattery, let percent = r.chargePercent, let full = r.fullChargeCapacity, full > 0,
              let volts = r.batteryVoltage, volts > 0, let external = r.externalConnected else { return nil }
        let draw: Double
        if external {
            guard let system = r.systemLoadW else { return nil }
            draw = system
        } else {
            guard let w = r.batteryW else { return nil }
            draw = -w
        }
        guard draw > PowerSnapshot.idleWatts else { return nil }
        onBattery = !external
        drawW = draw
        remainingWh = Double(full) / 1000 * volts * max(0, percent - Self.lowPercent) / 100
    }

    var isBelowFloor: Bool { remainingWh <= 0 }

    var minutesToLow: Int { max(0, Int((remainingWh / drawW * 60).rounded())) }

    /// Minutes gained if `watts` of draw went away. Nil when the share is too small to matter or
    /// too large to be believed (an app can't account for nearly the whole machine).
    func minutesSaved(byRemoving watts: Double) -> Int? {
        guard watts >= 0.1, watts < drawW * 0.9 else { return nil }
        let gained = (remainingWh / (drawW - watts) - remainingWh / drawW) * 60
        return gained >= 0.5 ? Int(gained.rounded()) : nil
    }
}
