import Foundation
import IOKit
import IOKit.ps

/// Every IOKit call PowerScope makes is in this file, except the two private frameworks a desktop
/// Mac's card reads (IOReport for the GPU, the HID event system for temperatures), which are in
/// DesktopSensors.swift. Charge limits come from a file, in ChargeLimitReader.swift.
///
/// Charge %, charging state, time estimates and the adapter's rating come from the public
/// IOPowerSources API. Everything else (live watts, temperature, health, which port is charging)
/// is undocumented IORegistry data that moves between macOS releases: macOS 27 moved Temperature
/// and DesignCapacity off AppleSmartBattery into AppleSmartBatteryPack. So each value is looked
/// up through a list of places, in order, and left nil when none of them has it.
/// When a future macOS renames something, this is the only file to change.
enum PowerReader {

    // MARK: - Undocumented IORegistry keys

    private enum Registry {
        static let batteryClass = "AppleSmartBattery"
        static let packClass = "AppleSmartBatteryPack"          // macOS 27+: per-pack data lives here
        static let powerSourceClass = "IOPortFeaturePowerSource" // one per power source on a port
        static let powerInClass = "IOPortFeaturePowerIn"         // one per port that can take power
        static let portClass = "AppleHPMInterface"               // the physical ports (USB-C, MagSafe)
        static let usbDeviceClass = "IOUSBHostDevice"

        /// Entries that IOKit creates when something is plugged into a port and removes when it's
        /// pulled out: the USB-PD link, a USB data connection, a power source offered by the partner,
        /// and the USB device itself. (The ports' CC entries are permanent, so they don't count.)
        static let portEventClasses = ["IOPortTransportComponentCCUSBPD", "IOPortTransportStateUSB",
                                       "IOPortFeaturePowerSource", "IOUSBHostDevice"]

        // AppleHPMInterface (port) and USB device keys
        static let connectionActive = "ConnectionActive"
        static let portTypeDescription = "PortTypeDescription"
        static let portNumber = "PortNumber"
        static let usbConnectString = "IOAccessoryUSBConnectString"   // "Device" = the Mac is USB host
        static let usbIOPort = "UsbIOPort"                       // on the USB port a device hangs off
        static let usbProductName = "USB Product Name"

        // AppleSmartBattery, top level
        static let batteryInstalled = "BatteryInstalled"
        static let currentCapacity = "CurrentCapacity"     // % on Apple silicon, mAh on Intel
        static let maxCapacity = "MaxCapacity"             // 100 on Apple silicon, mAh on Intel
        static let rawMaxCapacity = "AppleRawMaxCapacity"  // mAh (gone from the top level on macOS 27)
        static let designCapacity = "DesignCapacity"       // mAh
        static let cycleCount = "CycleCount"
        static let designCycleCount = "DesignCycleCount9C"
        static let temperature = "Temperature"             // 0.01 °C
        static let virtualTemperature = "VirtualTemperature"
        static let voltage = "Voltage"                     // mV
        static let amperage = "Amperage"                   // mA, signed
        static let instantAmperage = "InstantAmperage"
        static let isCharging = "IsCharging"
        static let externalConnected = "ExternalConnected"
        static let fullyCharged = "FullyCharged"
        static let avgTimeToFull = "AvgTimeToFull"         // minutes, 65535 = no estimate
        static let avgTimeToEmpty = "AvgTimeToEmpty"
        static let updateTime = "UpdateTime"               // Unix seconds of the gauge's last refresh
        static let adapterDetails = "AdapterDetails"
        static let chargerData = "ChargerData"
        static let notChargingReason = "NotChargingReason"
        static let batteryData = "BatteryData"
        static let fullChargeCapacity = "FullChargeCapacity"
        static let bestAdapterIndex = "BestAdapterIndex"
        static let portControllerInfo = "PortControllerInfo"
        static let portControllerMaxPower = "PortControllerMaxPower"   // mW
        static let powerOutDetails = "PowerOutDetails"

        // PowerTelemetryData (Apple silicon only), all mW / mV / mA
        static let telemetry = "PowerTelemetryData"
        static let systemPowerIn = "SystemPowerIn"
        static let systemVoltageIn = "SystemVoltageIn"
        static let systemCurrentIn = "SystemCurrentIn"
        static let systemLoad = "SystemLoad"
        static let batteryPower = "BatteryPower"           // signed, + charging

        // PowerOutDetails entries
        static let outWatts = "Watts"                      // despite the name, mW
        static let outPortIndex = "PortIndex"
        static let outVoltage = "AdapterVoltage"           // mV
        static let outCurrent = "Current"                  // mA

        // IOPortFeaturePowerSource / IOPortFeaturePowerIn
        static let winningOption = "WinningPowerSourceOption"
        static let optionVoltage = "Voltage (mV)"
        static let optionCurrent = "Max Current (mA)"
        static let optionPower = "Max Power (mW)"
        static let sourceName = "PowerSourceName"
        static let parentPortType = "ParentPortTypeDescription"
        static let parentBuiltInPortType = "ParentBuiltInPortTypeDescription"
        static let parentPortNumber = "ParentPortNumber"
        static let parentBuiltInPortNumber = "ParentBuiltInPortNumber"

        // Adapter details (also returned by the public IOPSCopyExternalPowerAdapterDetails)
        static let adapterVoltage = "AdapterVoltage"       // mV
        static let adapterName = "Name"
        static let adapterManufacturer = "Manufacturer"
        static let adapterModel = "Model"
        static let adapterIsWireless = "IsWireless"

        static let noEstimate = 65535
    }

    // MARK: - Reading

    static func read() -> PowerSnapshot {
        var s = PowerSnapshot()
        s.date = Date()

        let ps = internalBatteryDescription()                    // public
        let battery = services(matching: Registry.batteryClass).first?.properties
        let batteryData = battery?[Registry.batteryData] as? [String: Any]
        let pack = services(matching: Registry.packClass).first?.properties[Registry.batteryData] as? [String: Any]
        let telemetry = battery?[Registry.telemetry] as? [String: Any]

        s.hasBattery = ps != nil || (battery.map { bool($0[Registry.batteryInstalled]) ?? true } ?? false)

        // Charge: public API first.
        if let cur = double(ps?[kIOPSCurrentCapacityKey]), let max = double(ps?[kIOPSMaxCapacityKey]), max > 0 {
            s.chargePercent = min(100, cur / max * 100)
        } else if let cur = double(battery?[Registry.currentCapacity]), let max = double(battery?[Registry.maxCapacity]), max > 0 {
            s.chargePercent = min(100, cur / max * 100)
        }
        if let state = ps?[kIOPSPowerSourceStateKey] as? String {
            s.externalConnected = state == kIOPSACPowerValue
        } else {
            s.externalConnected = bool(battery?[Registry.externalConnected])
        }
        if !s.hasBattery, s.externalConnected == nil { s.externalConnected = true }   // desktops
        s.isCharging = bool(ps?[kIOPSIsChargingKey]) ?? bool(battery?[Registry.isCharging])
        s.fullyCharged = bool(ps?[kIOPSIsChargedKey]) ?? bool(battery?[Registry.fullyCharged])
        if let charger = battery?[Registry.chargerData] as? [String: Any], let reason = int(charger[Registry.notChargingReason]) {
            s.chargeInhibited = reason != 0
        }
        if s.hasBattery { s.limits = ChargeLimitReader.read() }

        // Battery voltage and current
        let mV = double(battery?[Registry.voltage]) ?? double(batteryData?[Registry.voltage]) ?? double(pack?[Registry.voltage])
        let mA = double(battery?[Registry.amperage]) ?? double(battery?[Registry.instantAmperage]) ?? double(pack?[Registry.amperage])
        s.batteryVoltage = mV.map { $0 / 1000 }
        s.batteryCurrent = mA.map { $0 / 1000 }

        // Watts. Prefer the direct telemetry; otherwise V × A.
        if let mW = double(telemetry?[Registry.batteryPower]) {
            s.batteryW = mW / 1000
        } else if let v = s.batteryVoltage, let a = s.batteryCurrent {
            s.batteryW = v * a
        }
        if s.externalConnected == false {
            s.incomingW = 0
        } else if let mW = double(telemetry?[Registry.systemPowerIn]) {
            s.incomingW = mW / 1000
        } else if let inV = double(telemetry?[Registry.systemVoltageIn]), let inA = double(telemetry?[Registry.systemCurrentIn]) {
            s.incomingW = inV * inA / 1_000_000
        }
        if let mW = double(telemetry?[Registry.systemLoad]), mW > 0 {
            s.systemLoadW = mW / 1000
        } else if let inW = s.incomingW, let bW = s.batteryW {
            s.systemLoadW = max(0, inW - bW)
        }
        // Desktops have no battery entry and no telemetry. The SMC's DC-in sensor is the whole Mac:
        // everything its built-in power supply delivers. The system-total sensor is the fallback.
        if !s.hasBattery, s.systemLoadW == nil, let w = desktopWatts() {
            s.incomingW = w
            s.systemLoadW = w
        }
        // Adapter and port
        if s.externalConnected != false {
            s.adapter = adapterInfo(publicAdapterDetails() ?? battery?[Registry.adapterDetails] as? [String: Any])
            s.port = activePort() ?? controllerPort(battery)
        }

        // Devices the Mac is powering. Live from the SMC's per-port sensors when it has them;
        // otherwise PowerOutDetails, which refreshes only once a minute.
        let connected = connectedUSBCPorts()
        let names = usbDeviceNamesByPort()
        let devicePorts = Set(connected.keys).subtracting(portsOfferingPower())
            .subtracting(s.port?.kind == .usbC ? [s.port?.number].compactMap { $0 } : [])
        s.accessoryOutputs = liveAccessoryOutputs(devicePorts: devicePorts, usbHost: connected, names: names)
            ?? accessoryOutputs(battery?[Registry.powerOutDetails])
        for i in s.accessoryOutputs.indices {
            guard let index = s.accessoryOutputs[i].portIndex, connected[index] != nil else { continue }
            s.accessoryOutputs[i].portNumber = index
            s.accessoryOutputs[i].deviceName = names[index]
        }

        // Time (minutes). IOPS reports 0 or -1 when it has no estimate; fall back to the gauge's averages.
        s.minutesToFull = positive(int(ps?[kIOPSTimeToFullChargeKey])) ?? estimate(battery?[Registry.avgTimeToFull])
        s.minutesToEmpty = positive(int(ps?[kIOPSTimeToEmptyKey])) ?? estimate(battery?[Registry.avgTimeToEmpty])

        // Health
        s.cycleCount = int(battery?[Registry.cycleCount]) ?? int(batteryData?[Registry.cycleCount]) ?? int(pack?[Registry.cycleCount])
        s.designCycleCount = int(battery?[Registry.designCycleCount]) ?? int(ps?["DesignCycleCount"])
        s.designCapacity = positive(int(battery?[Registry.designCapacity]) ?? int(batteryData?[Registry.designCapacity])
                                    ?? int(pack?[Registry.designCapacity]))
        s.fullChargeCapacity = positive(int(battery?[Registry.rawMaxCapacity]) ?? int(batteryData?[Registry.fullChargeCapacity])
                                        ?? int(pack?[Registry.rawMaxCapacity]) ?? intelMaxCapacity(battery))
        s.live = liveReading()
        s.telemetryDate = double(battery?[Registry.updateTime]).map { Date(timeIntervalSince1970: $0) }

        let temperatures: [Any?] = [battery?[Registry.temperature], batteryData?[Registry.temperature], pack?[Registry.temperature],
                                    battery?[Registry.virtualTemperature], pack?[Registry.virtualTemperature]]
        s.temperatureC = temperatures.lazy.compactMap { double($0).map { $0 / 100 } }.first { $0 > -20 && $0 < 90 }

        return s
    }

    // MARK: - Live watts (SMC)

    /// The battery's IORegistry entry refreshes only once a minute, so its watts can sit unchanged
    /// for a long time. The SMC's power sensors update about once a second. Checked on a MacBook Air
    /// M3 (macOS 27): `PDTR` equals PowerTelemetryData's SystemPowerIn at every registry refresh.
    /// `SBAP`'s sign convention isn't known, so PowerMonitor checks it against the registry.
    /// nil when this Mac's SMC doesn't have the keys (Intel, or a future rename).
    private static func liveReading() -> LiveReading? {
        guard let smc = SMC.shared, let input = smc.float(SMCKey.dcInPower) else { return nil }
        return LiveReading(incoming: max(0, input), battery: smc.float(SMCKey.batteryPower))
    }

    /// A desktop Mac's whole draw. Checked on a Mac mini (M6), macOS 27.2: `PDTR` and `PSTR` read the
    /// same watts, with `PSTR` one second behind, and both rose 12 W with six busy cores.
    private static func desktopWatts() -> Double? {
        guard let smc = SMC.shared else { return nil }
        return (smc.float(SMCKey.dcInPower) ?? smc.float(SMCKey.systemTotal)).map { max(0, $0) }
    }

    /// The first fan's speed and range, and how many fans there are. nil on a fanless Mac.
    /// `FNum`, `F0Ac`, `F0Mn` and `F0Mx` are the SMC's long-standing fan keys.
    static func fan() -> FanReading? {
        guard let smc = SMC.shared, let count = smc.uint(SMCKey.fanCount), count > 0,
              let rpm = smc.float(SMCKey.fanActual) else { return nil }
        return FanReading(rpm: max(0, rpm), minRPM: smc.float(SMCKey.fanMin), maxRPM: smc.float(SMCKey.fanMax),
                          count: Int(count))
    }

    /// "Mac mini (M6)": `product-name` on the device tree's `product` node (Apple silicon). nil on
    /// Intel, which doesn't have it.
    static func modelName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let data = property(entry, "product-name") as? Data else { return nil }
        return string(String(decoding: data.prefix { $0 != 0 }, as: UTF8.self))
    }

    private enum SMCKey {
        static let dcInPower = "PDTR"      // W, power coming in from the adapter (desktops: the power supply)
        static let systemTotal = "PSTR"    // W, the whole system
        static let batteryPower = "SBAP"   // W, battery; sign checked at run time
        static let fanCount = "FNum"       // ui8
        static let fanActual = "F0Ac"      // rpm
        static let fanMin = "F0Mn"
        static let fanMax = "F0Mx"
        // Per port n: "D{n}JV" volts and "D{n}JI" amps the port is supplying to a device. Index n is the
        // same index PowerOutDetails reports as PortIndex, and matched USB-C port n on this Mac.
        static func outVoltage(_ n: Int) -> String { "D\(n)JV" }
        static func outCurrent(_ n: Int) -> String { "D\(n)JI" }
        static let portIndices = 1...4
    }

    /// One row per connected USB-C port whose partner isn't offering power (so it isn't a charger
    /// or dock), with the power going out of it, about once a second. A row is `confirmed` once
    /// watts flow or the Mac is USB host to something there; until then the device may still be
    /// negotiating. nil when the SMC doesn't have the per-port keys.
    private static func liveAccessoryOutputs(devicePorts: Set<Int>, usbHost: [Int: Bool],
                                             names: [Int: String]) -> [AccessoryOutput]? {
        guard let smc = SMC.shared else { return nil }
        var readings: [Int: (volts: Double, amps: Double)] = [:]
        for n in SMCKey.portIndices {
            if let volts = smc.float(SMCKey.outVoltage(n)), let amps = smc.float(SMCKey.outCurrent(n)) {
                readings[n] = (volts, amps)
            }
        }
        guard !readings.isEmpty else { return nil }
        return devicePorts.sorted().map { n in
            let r = readings[n]
            let watts = max(0, (r?.volts ?? 0) * (r?.amps ?? 0))
            var row = AccessoryOutput(portIndex: n, watts: watts, voltage: r?.volts, current: r?.amps)
            row.confirmed = watts >= 0.25 || usbHost[n] == true || names[n] != nil
            return row
        }
    }

    /// Closes the SMC connection, the one device handle PowerScope keeps open between reads.
    /// The next read reopens it.
    static func releaseHardware() {
        SMC.close()
    }

    // MARK: - Change notifications (public)

    /// Calls `handler` on the main run loop whenever a power source is attached, removed or
    /// changes state. Keep the returned object alive for as long as you want the calls.
    static func observeChanges(_ handler: @escaping () -> Void) -> AnyObject? {
        let observer = PowerChangeObserver(handler)
        let context = Unmanaged.passUnretained(observer).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerChangeObserver>.fromOpaque(context).takeUnretainedValue().handler()
        }, context)?.takeRetainedValue() else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        observer.source = source
        return observer
    }

    /// Calls `handler` on the main run loop the moment something is plugged into or pulled out of a
    /// port (charger, phone, drive, dock). Several calls arrive per plug; callers should coalesce.
    static func observePortChanges(_ handler: @escaping () -> Void) -> AnyObject? {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
        let observer = PortChangeObserver(port: port, handler: handler)
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        let context = Unmanaged.passUnretained(observer).toOpaque()
        let callback: IOServiceMatchingCallback = { context, iterator in
            PortChangeObserver.drain(iterator)
            guard let context else { return }
            Unmanaged<PortChangeObserver>.fromOpaque(context).takeUnretainedValue().handler()
        }
        for className in Registry.portEventClasses {
            for type in [kIOFirstPublishNotification, kIOTerminatedNotification] {
                var iterator: io_iterator_t = 0
                guard IOServiceAddMatchingNotification(port, type, IOServiceMatching(className), callback, context, &iterator)
                        == KERN_SUCCESS else { continue }
                PortChangeObserver.drain(iterator)   // arms it; entries that already exist aren't changes
                observer.iterators.append(iterator)
            }
        }
        return observer
    }

    // MARK: - Public IOPowerSources

    private static func internalBatteryDescription() -> [String: Any]? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any]
            else { continue }
            if description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType { return description }
        }
        return nil
    }

    private static func publicAdapterDetails() -> [String: Any]? {
        IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
    }

    private static func adapterInfo(_ details: [String: Any]?) -> AdapterInfo? {
        guard let details, !details.isEmpty else { return nil }
        var info = AdapterInfo()
        info.ratedW = positive(double(details[kIOPSPowerAdapterWattsKey]))
        info.voltage = positive(double(details[Registry.adapterVoltage])).map { $0 / 1000 }
        info.current = positive(double(details[kIOPSPowerAdapterCurrentKey])).map { $0 / 1000 }
        info.isWireless = bool(details[Registry.adapterIsWireless])
        let maker = [string(details[Registry.adapterManufacturer]), string(details[Registry.adapterModel])].compactMap { $0 }
        info.name = string(details[Registry.adapterName]) ?? (maker.isEmpty ? nil : maker.joined(separator: " "))
        return info
    }

    // MARK: - Ports

    /// The power source macOS picked. Each port that offers power gets an IOPortFeaturePowerSource
    /// child under its "Power In" feature, and the one in use carries a WinningPowerSourceOption.
    /// (ConnectionActive and Power In's own "Active" flag aren't reliable: they're also true for data
    /// devices, and false on the charging port.)
    private static func activePort() -> PowerPort? {
        let candidates = services(matching: Registry.powerSourceClass).compactMap { entry -> (PowerPort, Double, Bool)? in
            let p = entry.properties
            guard let win = p[Registry.winningOption] as? [String: Any] else { return nil }
            let typeName = string(p[Registry.parentPortType]) ?? string(p[Registry.parentBuiltInPortType]) ?? "Port"
            let mV = double(win[Registry.optionVoltage])
            let mA = double(win[Registry.optionCurrent])
            let mW = double(win[Registry.optionPower]) ?? (mV.flatMap { v in mA.map { v * $0 / 1000 } })
            let port = PowerPort(kind: kind(of: typeName), typeName: typeName,
                                 number: int(p[Registry.parentPortNumber]) ?? int(p[Registry.parentBuiltInPortNumber]),
                                 sourceName: string(p[Registry.sourceName]),
                                 negotiatedVoltage: mV.map { $0 / 1000 }, negotiatedCurrent: mA.map { $0 / 1000 },
                                 negotiatedW: mW.map { $0 / 1000 })
            return (port, mW ?? 0, entry.name.contains("[*]"))   // ioreg marks the elected source with [*]
        }
        guard var best = candidates.max(by: { ($0.2 ? 1 : 0, $0.1) < ($1.2 ? 1 : 0, $1.1) })?.0 else { return nil }
        let sameType = services(matching: Registry.powerInClass).filter {
            string($0.properties[Registry.parentPortType]) == best.typeName
        }
        best.isOnlyPortOfKind = sameType.count == 1
        return best
    }

    /// Fallback when there are no power-source entries: the battery says which port controller
    /// it's charging from, but not which physical port that is.
    private static func controllerPort(_ battery: [String: Any]?) -> PowerPort? {
        guard let index = int(battery?[Registry.bestAdapterIndex]),
              let controllers = battery?[Registry.portControllerInfo] as? [[String: Any]],
              controllers.indices.contains(index),
              let mW = positive(double(controllers[index][Registry.portControllerMaxPower])) else { return nil }
        return PowerPort(kind: .other, typeName: "Port", controllerIndex: index, negotiatedW: mW / 1000)
    }

    private static func kind(of typeName: String) -> PowerPort.Kind {
        let name = typeName.lowercased()
        if name.contains("magsafe") { return .magSafe }
        if name.contains("usb-c") || name.contains("usbc") || name.contains("thunderbolt") { return .usbC }
        return .other
    }

    private static func accessoryOutputs(_ value: Any?) -> [AccessoryOutput] {
        guard let entries = value as? [[String: Any]] else { return [] }
        return entries.compactMap { e in
            let mV = double(e[Registry.outVoltage])
            let mW = double(e[Registry.outWatts]) ?? (mV.flatMap { v in double(e[Registry.outCurrent]).map { v * $0 / 1000 } })
            guard let mW, mW >= 250 else { return nil }
            return AccessoryOutput(portIndex: int(e[Registry.outPortIndex]), watts: mW / 1000, voltage: mV.map { $0 / 1000 })
        }
    }

    /// USB-C ports with something plugged in, by port number (Port-USB-C@2 → 2), each with whether
    /// the Mac is USB host to whatever is there (it reports "Device" as the USB connect type).
    private static func connectedUSBCPorts() -> [Int: Bool] {
        var ports: [Int: Bool] = [:]
        for entry in services(matching: Registry.portClass) {
            let p = entry.properties
            guard bool(p[Registry.connectionActive]) == true,
                  kind(of: string(p[Registry.portTypeDescription]) ?? "") == .usbC,
                  let number = int(p[Registry.portNumber]) else { continue }
            ports[number] = string(p[Registry.usbConnectString]) == "Device"
        }
        return ports
    }

    /// USB-C ports whose partner offers the Mac power (a charger, dock or display): those have
    /// power-source entries under their Power In feature. A phone the Mac is charging has none.
    private static func portsOfferingPower() -> Set<Int> {
        Set(services(matching: Registry.powerSourceClass).compactMap { entry -> Int? in
            let p = entry.properties
            guard kind(of: string(p[Registry.parentPortType]) ?? "") == .usbC else { return nil }
            return int(p[Registry.parentPortNumber]) ?? int(p[Registry.parentBuiltInPortNumber])
        })
    }

    /// The name of the USB device plugged straight into each USB-C port. A device's parent is the
    /// USB port it hangs off, whose UsbIOPort names the physical port. Devices behind a hub or dock
    /// sit under the hub's ports instead, so they're left out.
    private static func usbDeviceNamesByPort() -> [Int: String] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(Registry.usbDeviceClass), &iterator) == KERN_SUCCESS
        else { return [:] }
        defer { IOObjectRelease(iterator) }
        var names: [Int: String] = [:]
        var device = IOIteratorNext(iterator)
        while device != 0 {
            var parent: io_registry_entry_t = 0
            if IORegistryEntryGetParentEntry(device, kIOServicePlane, &parent) == KERN_SUCCESS {
                if let path = property(parent, Registry.usbIOPort) as? String,
                   let number = usbCPortNumber(inPath: path), names[number] == nil,
                   let name = string(property(device, Registry.usbProductName)) {
                    names[number] = name
                }
                IOObjectRelease(parent)
            }
            IOObjectRelease(device)
            device = IOIteratorNext(iterator)
        }
        return names
    }

    /// ".../Port-USB-C@2" → 2
    private static func usbCPortNumber(inPath path: String) -> Int? {
        guard let last = path.split(separator: "/").last, last.hasPrefix("Port-USB-C@") else { return nil }
        return Int(last.dropFirst("Port-USB-C@".count))
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    // MARK: - IORegistry plumbing

    private static func services(matching className: String) -> [(name: String, properties: [String: Any])] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [(String, [String: Any])] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any] {
                var name = [CChar](repeating: 0, count: 128)   // io_name_t
                IORegistryEntryGetName(service, &name)
                result.append((String(cString: name), dict))
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return result
    }

    // MARK: - Value helpers

    /// IOKit stores signed values (Amperage, BatteryPower) as 64-bit two's complement; ioreg prints
    /// them as huge unsigned numbers, but NSNumber reads them back signed.
    private static func double(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue.isFinite ? n.doubleValue : nil
    }

    private static func int(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.intValue
    }

    private static func bool(_ value: Any?) -> Bool? { (value as? NSNumber)?.boolValue }

    private static func string(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func positive<T: Comparable & Numeric>(_ value: T?) -> T? {
        guard let value, value > 0 else { return nil }
        return value
    }

    private static func estimate(_ value: Any?) -> Int? {
        guard let minutes = int(value), minutes > 0, minutes < Registry.noEstimate else { return nil }
        return minutes
    }

    /// Intel reports MaxCapacity in mAh; Apple silicon reports it as a percentage (100).
    private static func intelMaxCapacity(_ battery: [String: Any]?) -> Int? {
        guard let max = int(battery?[Registry.maxCapacity]), max > 100 else { return nil }
        return max
    }
}

/// A read-only connection to the AppleSMC user client (no privileges needed to read).
/// The parameter block must match the kernel's C struct byte for byte: 80 bytes.
private final class SMC {
    /// Opened on first use. Closed before sleep (`PowerReader.releaseHardware()`) and reopened by the
    /// first read after wake. Used only from the main thread.
    static var shared: SMC? {
        if cached == nil, !unavailable {
            cached = SMC()
            unavailable = cached == nil
        }
        return cached
    }
    private static var cached: SMC?
    private static var unavailable = false

    static func close() {
        cached = nil          // deinit closes the connection
        unavailable = false   // try again after wake
    }

    private var connection: io_connect_t = 0

    private init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }

    deinit { IOServiceClose(connection) }

    /// A key's value when the SMC stores it as a 32-bit float ("flt "), the type power sensors use.
    func float(_ key: String) -> Double? {
        var info = Param(key: Self.fourCC(key), command: Command.keyInfo)
        guard let keyInfo = call(&info), keyInfo.keyInfo.dataType == Self.fourCC("flt "), keyInfo.keyInfo.dataSize == 4 else { return nil }
        var read = Param(key: Self.fourCC(key), command: Command.readKey)
        read.keyInfo.dataSize = keyInfo.keyInfo.dataSize
        guard let out = call(&read) else { return nil }
        let value = withUnsafeBytes(of: out.bytes) { Double($0.loadUnaligned(as: Float32.self)) }
        return value.isFinite ? value : nil
    }

    /// A key's value when the SMC stores it as an unsigned integer ("ui8 ", "ui16", "ui32").
    func uint(_ key: String) -> UInt32? {
        var info = Param(key: Self.fourCC(key), command: Command.keyInfo)
        guard let keyInfo = call(&info), [Self.fourCC("ui8 "), Self.fourCC("ui16"), Self.fourCC("ui32")].contains(keyInfo.keyInfo.dataType),
              (1...4).contains(keyInfo.keyInfo.dataSize) else { return nil }
        var read = Param(key: Self.fourCC(key), command: Command.readKey)
        read.keyInfo.dataSize = keyInfo.keyInfo.dataSize
        guard let out = call(&read) else { return nil }
        return withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(keyInfo.keyInfo.dataSize))) }.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private enum Command {
        static let readKey: UInt8 = 5
        static let keyInfo: UInt8 = 9
    }

    private func call(_ input: inout Param) -> Param? {
        var output = Param()
        var size = MemoryLayout<Param>.stride
        let result = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<Param>.stride, &output, &size)
        return result == KERN_SUCCESS && output.result == 0 ? output : nil
    }

    private static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    private struct PowerLimits { var version: UInt16 = 0, length: UInt16 = 0; var cpu: UInt32 = 0, gpu: UInt32 = 0, memory: UInt32 = 0 }
    private struct KeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var attributes: UInt8 = 0
        var padding: (UInt8, UInt8, UInt8) = (0, 0, 0)    // C pads this struct to 12 bytes
    }
    private struct Param {
        var key: UInt32 = 0
        var version = Version()
        var limits = PowerLimits()
        var keyInfo = KeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

        init() {}
        init(key: UInt32, command: UInt8) {
            self.key = key
            self.command = command
        }
    }
}

/// Owns the IOKit notification port and its iterators. Destroying the port stops the callbacks.
private final class PortChangeObserver {
    let handler: () -> Void
    var iterators: [io_iterator_t] = []
    private let port: IONotificationPortRef

    init(port: IONotificationPortRef, handler: @escaping () -> Void) {
        self.port = port
        self.handler = handler
    }

    /// Each notification must empty its iterator, or IOKit stops sending them.
    static func drain(_ iterator: io_iterator_t) {
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
    }

    deinit {
        iterators.forEach { IOObjectRelease($0) }
        IONotificationPortDestroy(port)
    }
}

/// Owns the IOPS run loop source. Removing it on deinit stops the callbacks.
private final class PowerChangeObserver {
    let handler: () -> Void
    var source: CFRunLoopSource?

    init(_ handler: @escaping () -> Void) { self.handler = handler }

    deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }
}
