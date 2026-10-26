import UIKit

/// Everything the iPhone app reads lives here.
///
/// What iOS 27 lets an app see, checked on an iPhone 16 Pro: UIDevice's battery level and state
/// (public), and IOPowerSources' battery and charger dictionaries (exported by IOKit, header not in
/// the SDK). The battery's IORegistry entry shows apps only `ExternalConnected`, and the SMC can't be
/// opened, so live watts, voltage, current, temperature, health and cycle count aren't available.
enum PhonePowerReader {
    /// Once per launch: everything iOS hands us, so the card can be built from what's actually there.
    private static var dumped = false

    static func read() -> PhoneReading {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        #if DEBUG
        if !dumped {
            dumped = true
            dumpSources()
        }
        #endif
        var r = PhoneReading()
        r.batteryState = device.batteryState
        if device.batteryLevel >= 0 { r.percent = Double(device.batteryLevel) * 100 }
        r.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        r.thermal = ProcessInfo.processInfo.thermalState

        if let battery = internalBattery() {
            if let cur = number(battery["Current Capacity"]), let max = number(battery["Max Capacity"]), max > 0 {
                r.percent = min(100, cur / max * 100)      // whole percent, no 5% steps
            }
            if let state = battery["Power Source State"] as? String { r.externalConnected = state == "AC Power" }
            if bool(battery["Raw External Connected"]) == true { r.externalConnected = true }
            r.isCharging = bool(battery["Is Charging"])
            r.finishingCharge = bool(battery["Is Finishing Charge"])
            r.minutesToFull = minutes(battery["Time to Full Charge"])
            r.minutesToEmpty = minutes(battery["Time to Empty"])
        }
        // UIKit reports a plug or unplug the instant it happens; the IOPowerSources snapshot can lag
        // a poll or two behind. When UIKit is definite, it wins, so the title, the ring's spark and the
        // flow dots all switch together at the moment of the plug. IOPowerSources fills in the rest.
        switch device.batteryState {
        case .charging:
            r.externalConnected = true
            r.isCharging = true
        case .full:
            r.externalConnected = true
            r.isCharging = r.isCharging ?? false
        case .unplugged:
            r.externalConnected = false
            r.isCharging = false
        case .unknown:
            if r.externalConnected == nil { r.externalConnected = false }
            if r.isCharging == nil { r.isCharging = false }
        @unknown default:
            break
        }
        if r.externalConnected == true { r.charger = charger() }
        #if DEBUG
        logTransition(r)
        #endif
        return r
    }

    #if DEBUG
    private static var lastLogged: (Bool?, Bool?)?
    /// One console line per plug / charge change, timestamped, for checking how fast the card reacts.
    private static func logTransition(_ r: PhoneReading) {
        let now = (r.externalConnected, r.isCharging)
        guard lastLogged == nil || lastLogged! != now else { return }
        lastLogged = now
        print("PowerScope \(Date()) external=\(String(describing: r.externalConnected)) charging=\(String(describing: r.isCharging)) uidevice=\(UIDevice.current.batteryState.rawValue) state=\(r.state)")
    }
    #endif

    /// Prints every power-source dictionary and the charger details, key by key.
    private static func dumpSources() {
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for (i, source) in list.enumerated() {
                let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] ?? [:]
                for key in d.keys.sorted() { print("PowerScopeProbe source[\(i)] \(key) = \(d[key] ?? "nil")") }
            }
        } else {
            print("PowerScopeProbe no power sources list")
        }
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] ?? [:]
        for key in adapter.keys.sorted() { print("PowerScopeProbe adapter \(key) = \(adapter[key] ?? "nil")") }
        print("PowerScopeProbe uidevice level=\(UIDevice.current.batteryLevel) state=\(UIDevice.current.batteryState.rawValue) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled) thermal=\(ProcessInfo.processInfo.thermalState.rawValue)")
    }

    private static func internalBattery() -> [String: Any]? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] else { continue }
            if d["Type"] as? String == "InternalBattery" { return d }
        }
        return nil
    }

    /// The charger iOS negotiated with: rated watts, voltage and current, wired or wireless, and the
    /// USB-PD voltage options it offered (`UsbHvcMenu`).
    private static func charger() -> Charger? {
        guard let d = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any], !d.isEmpty else { return nil }
        var c = Charger()
        c.watts = positive(number(d["Watts"]))
        c.volts = positive(number(d["AdapterVoltage"])).map { $0 / 1000 }
        c.amps = positive(number(d["Current"])).map { $0 / 1000 }
        c.wireless = bool(d["IsWireless"])
        c.name = text(d["Name"]) ?? text(d["Manufacturer"])
        c.kind = text(d["Description"])
        // The input current limit iOS set for this charger, in mA. Not in any header; seen on the device.
        c.inputLimitAmps = positive(number(d["PMUConfiguration"])).map { $0 / 1000 }
        c.powerTier = number(d["AdapterPowerTier"]).map { Int($0) }
        if let menu = d["UsbHvcMenu"] as? [[String: Any]] {
            c.options = menu.compactMap { o in
                guard let v = number(o["MaxVoltage"]), let a = number(o["MaxCurrent"]) else { return nil }
                return ChargerOption(volts: v / 1000, amps: a / 1000)
            }
        }
        return c
    }

    /// "iPhone17,1" → "iPhone 16 Pro". Unknown models just say iPhone.
    static var modelName: String {
        var info = utsname()
        uname(&info)
        let id = withUnsafeBytes(of: info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let names = ["iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16",
                     "iPhone17,4": "iPhone 16 Plus", "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
                     "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus", "iPhone14,3": "iPhone 13 Pro Max",
                     "iPhone18,3": "iPhone 17"]
        return names[id] ?? "iPhone"
    }

    private static func number(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue
    }
    private static func bool(_ v: Any?) -> Bool? { (v as? NSNumber)?.boolValue }
    private static func positive(_ v: Double?) -> Double? { v.flatMap { $0 > 0 ? $0 : nil } }
    /// iOS uses 0 and -1 for "no estimate".
    private static func minutes(_ v: Any?) -> Int? { number(v).flatMap { $0 > 0 ? Int($0) : nil } }
    private static func text(_ v: Any?) -> String? {
        guard let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}

struct PhoneReading: Equatable {
    var date = Date()
    var percent: Double?
    var batteryState: UIDevice.BatteryState = .unknown
    var externalConnected: Bool?
    var isCharging: Bool?
    var finishingCharge: Bool?
    var minutesToFull: Int?
    var minutesToEmpty: Int?
    var charger: Charger?
    var lowPowerMode = false
    var thermal: ProcessInfo.ThermalState = .nominal

    /// The same states the Mac app uses, minus the ones that need live watts.
    var state: PowerState {
        guard let external = externalConnected else { return .unknown }
        guard external else { return .onBattery }
        if isCharging == true { return .charging }
        if batteryState == .full || (percent ?? 0) >= 100 { return .full }
        return .holding
    }
}

struct Charger: Equatable {
    var watts: Double?
    var volts: Double?
    var amps: Double?
    var wireless: Bool?
    var name: String?
    var kind: String?             // iOS's own description, e.g. "pd charger"
    var inputLimitAmps: Double?   // what iOS lets the phone draw from it
    var powerTier: Int?           // iOS's undocumented charger tier
    var options: [ChargerOption] = []
}

struct ChargerOption: Equatable {
    var volts: Double
    var amps: Double
}
