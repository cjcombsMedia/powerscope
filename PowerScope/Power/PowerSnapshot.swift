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
            if w > Self.idleWatts { return .charging }
            if w < -Self.idleWatts { return .drainingOnAdapter }
        }
        if isCharging == true && chargeInhibited != true && fullyCharged != true { return .charging }
        if fullyCharged == true || (chargePercent ?? 0) >= 100 { return .full }
        return .holding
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
