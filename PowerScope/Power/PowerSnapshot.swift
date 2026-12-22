import Foundation

/// One reading of everything PowerScope shows. Every value is optional: nil means this Mac
/// doesn't report it, and the UI says "Not available on this Mac" instead of showing zero.
struct PowerSnapshot: Equatable {
    var date = Date.distantPast
    var hasBattery = false

    // Charge
    var chargePercent: Double?
    var isCharging: Bool?
    var externalConnected: Bool?
    var fullyCharged: Bool?
    /// The charger is holding the charge (Optimized Charging, a charge limit, heat).
    var chargeInhibited: Bool?
    /// The charge limits macOS has in force.
    var limits = ChargeLimits()

    // Power flow, in watts
    var incomingW: Double?            // adapter → Mac
    var systemLoadW: Double?          // what the Mac itself is using
    var batteryW: Double?             // + into the battery, − out of it
    var accessoryOutputs: [AccessoryOutput] = []

    var adapter: AdapterInfo?
    var port: PowerPort?

    // Time, in minutes
    var minutesToFull: Int?
    var minutesToEmpty: Int?

    // Health
    var cycleCount: Int?
    var designCycleCount: Int?
    var fullChargeCapacity: Int?      // mAh
    var designCapacity: Int?          // mAh
    var temperatureC: Double?
    var batteryVoltage: Double?       // V
    var batteryCurrent: Double?       // A, + charging

    /// Raw once-a-second sensor values from the SMC, when this Mac has them.
    var live: LiveReading?
    /// True when the watts above come from `live` rather than the once-a-minute registry.
    var isLive = false
    /// When the battery's IORegistry entry last refreshed.
    var telemetryDate: Date?

    /// Desktop Macs (no battery) only, and only while the card is open: GPU, CPU, fan, temperatures.
    var desktop: DesktopReading?

    static let empty = PowerSnapshot()
}

/// What a desktop Mac's card shows in place of the battery. Every value is optional for the same
/// reason as the snapshot's: nil means this Mac doesn't report it.
struct DesktopReading: Equatable {
    /// "Mac mini (M6)", from the IORegistry.
    var modelName: String?
    /// The GPU's own energy counter (IOReport), in watts. Needs two samples.
    var gpuW: Double?
    var gpuSupported = false
    /// All cores, 0–100. Needs two samples.
    var cpuLoad: Double?
    var cpuCores: Int?
    var fan: FanReading?
    /// The hottest of the chip's die sensors, and how many there are.
    var chipTemperatureC: Double?
    var chipSensorCount = 0
    var ssdTemperatureC: Double?
    var thermal: ThermalLevel = .nominal
}

struct FanReading: Equatable {
    var rpm: Double
    var minRPM: Double?
    var maxRPM: Double?
    var count = 1
}

/// `ProcessInfo.thermalState`, in words.
enum ThermalLevel: Int, Equatable {
    case nominal, fair, serious, critical

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    var word: String {
        switch self {
        case .nominal: "Cool"
        case .fair: "Warm"
        case .serious: "Hot"
        case .critical: "Critical"
        }
    }
}

/// What macOS is keeping the charge at or below, in percent. nil: no such limit, or not known.
struct ChargeLimits: Equatable {
    /// Set by the user: System Settings > Battery > Charging > Charge Limit.
    var manual: Int?
    /// Optimized Battery Charging waiting at a lower level until the Mac is likely to be unplugged.
    var optimizedHold: Int?

    /// The SF Symbol for "the charge is limited", in the menu bar and on the card.
    static let symbol = "checkmark.shield.fill"

    /// The one that counts right now: the lowest.
    var current: Int? { [manual, optimizedHold].compactMap { $0 }.min() }
    /// Optimized Charging, not the user's own limit, is what's stopping the charge.
    var isOptimizedHold: Bool { optimizedHold != nil && optimizedHold == current && optimizedHold != manual }
}

struct LiveReading: Equatable {
    var incoming: Double              // W from the adapter
    var battery: Double?              // W, sign as the SMC reports it (unverified)
}

struct AdapterInfo: Equatable {
    var name: String?
    var ratedW: Double?
    var voltage: Double?              // V
    var current: Double?              // A
    var isWireless: Bool?
}

/// The physical port the power is coming in on, as far as macOS says.
struct PowerPort: Equatable {
    enum Kind: Equatable { case magSafe, usbC, other }

    var kind: Kind
    var typeName: String              // "MagSafe 3", "USB-C"
    /// macOS's port number (Port-USB-C@1 → 1). It doesn't say where on the case that port is.
    var number: Int?
    /// Only set by the fallback path: an index into the battery's PortControllerInfo list.
    var controllerIndex: Int?
    var sourceName: String?           // "USB-PD", "Brick ID"…
    var negotiatedVoltage: Double?    // V
    var negotiatedCurrent: Double?    // A
    var negotiatedW: Double?
    /// The Mac has one port of this type (one MagSafe), so there's no doubt which one it is.
    var isOnlyPortOfKind = false
}

/// Power the Mac is sending out to a USB-C device.
struct AccessoryOutput: Equatable, Identifiable {
    var portIndex: Int?
    var watts: Double
    var voltage: Double?
    var current: Double?
    /// The USB-C port number, when macOS reports a device connected on the port this index maps to.
    var portNumber: Int?
    /// The USB device's own name ("iPhone"), when it has a data connection.
    var deviceName: String?
    /// Clear evidence something is drawing power here: watts flowing, or a USB data connection.
    /// A port with no evidence yet (just plugged in, still negotiating) is only shown once it has had some.
    var confirmed = true
    /// When PowerScope first saw this device (set by PowerMonitor).
    var connectedSince: Date?
    var id: Int { portIndex ?? -1 }
}

struct PowerSample: Equatable {
    let date: Date
    let incomingW: Double?
    let systemLoadW: Double?
    var gpuW: Double? = nil
}

enum PowerState: Equatable {
    case charging
    case holding               // plugged in, not charging (Optimized Charging, charge limit)
    case full
    case drainingOnAdapter     // plugged in, but the Mac uses more than the adapter supplies
    case onBattery
    case noBattery
    case unknown
}

extension PowerSnapshot {
    /// Battery flow under this many watts counts as idle, so the state doesn't flicker.
    static let idleWatts = 0.5

    var state: PowerState {
        guard hasBattery else { return externalConnected == true ? .full : .noBattery }
        guard let external = externalConnected else { return .unknown }
        guard external else { return .onBattery }
        if let w = batteryW {
            let idle = isAtLimit ? Self.idleWattsAtLimit : Self.idleWatts
            if w > idle { return .charging }
            if w < -idle { return .drainingOnAdapter }
        }
        if isCharging == true && chargeInhibited != true && fullyCharged != true && !isAtLimit { return .charging }
        if (chargePercent ?? 0) >= 100 { return .full }
        // macOS also reports "charged" once it reaches a charge limit. 80% isn't full.
        if fullyCharged == true, limits.current == nil, (chargePercent ?? 100) >= Self.nearlyFull { return .full }
        return .holding
    }

    /// Holding at a limit, macOS tops the battery up or lets it slip by a watt or so (0.7 W seen here).
    private static let idleWattsAtLimit = 2.0

    /// On the limit, give or take a point.
    private var isAtLimit: Bool {
        guard let limit = limits.current, let percent = chargePercent else { return false }
        return abs(percent - Double(limit)) <= 1
    }

    /// Without a limit, macOS calls a battery charged a little short of 100%.
    private static let nearlyFull = 95.0

    /// Plugged in above the limit: macOS runs the Mac from the battery until the charge is down to it.
    /// (Seen here: 95% to 80% in 17 minutes on the adapter when Optimized Charging took hold.)
    var isDrainingToLimit: Bool {
        guard state == .drainingOnAdapter, let limit = limits.current, let percent = chargePercent else { return false }
        return percent > Double(limit)
    }

    /// Holding because of the limit. Apple stops "within a few percentage points" of it, so further
    /// below than that something else (heat, a weak charger) is holding the charge.
    var isHoldingAtLimit: Bool {
        guard state == .holding, let limit = limits.current, let percent = chargePercent else { return false }
        return percent >= Double(limit) - 5
    }

    /// Plugged in and charged past the user's own limit without draining back to it.
    var isPastManualLimit: Bool {
        guard state == .charging || state == .full || state == .holding,
              let limit = limits.manual, let percent = chargePercent else { return false }
        return percent > Double(limit) + 1
    }

    var healthPercent: Double? {
        guard let full = fullChargeCapacity, let design = designCapacity, design > 0, full > 0 else { return nil }
        return Double(full) / Double(design) * 100
    }

    var temperatureF: Double? { temperatureC.map { $0 * 9 / 5 + 32 } }

    var accessoryW: Double { accessoryOutputs.reduce(0) { $0 + $1.watts } }

    /// A desktop Mac: a reading has arrived and it found no battery. Before the first reading
    /// this is false, so a laptop never flashes the desktop card.
    var isDesktop: Bool { date != .distantPast && !hasBattery }
}
