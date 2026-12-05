import Foundation
import Darwin

/// The extra readings a desktop Mac's card shows: GPU watts, CPU load, fan, chip and SSD
/// temperatures, the thermal state and the model name.
///
/// Runs only while the card is open on a Mac without a battery, on the main thread, once per
/// poll. `stop()` closes the IOReport subscription and the HID client, so nothing is held
/// between card openings.
///
/// Two of the sources are private frameworks: IOReport (the GPU's energy counter, the same one
/// `powermetrics` reads) and the HID event system's temperature sensors. Their functions are
/// looked up at run time with `dlsym`, so if a future macOS drops one, that reading is simply nil
/// and the card says "Not available on this Mac". Neither needs any privileges.
@MainActor
final class DesktopSampler {
    private var gpu: GPUEnergySampler?
    private var gpuTried = false
    private var temperatures: TemperatureSensors?
    private var temperaturesTried = false
    private var cpu = CPULoadSampler()
    private lazy var modelName: String? = PowerReader.modelName()

    func sample() -> DesktopReading {
        var r = DesktopReading()
        r.modelName = modelName
        r.thermal = ThermalLevel(ProcessInfo.processInfo.thermalState)
        r.fan = PowerReader.fan()

        if !gpuTried {
            gpuTried = true
            gpu = GPUEnergySampler()
        }
        r.gpuSupported = gpu != nil
        r.gpuW = gpu?.sample()

        let load = cpu.sample()
        r.cpuLoad = load.percent
        r.cpuCores = load.cores

        if !temperaturesTried {
            temperaturesTried = true
            temperatures = TemperatureSensors()
        }
        if let t = temperatures?.read() {
            r.chipTemperatureC = t.chipMax
            r.chipSensorCount = t.chipCount
            r.ssdTemperatureC = t.ssd
        }
        return r
    }

    /// Releases the IOReport subscription and the HID client. The next `sample()` opens them again.
    func stop() {
        gpu = nil
        gpuTried = false
        temperatures = nil
        temperaturesTried = false
        cpu = CPULoadSampler()
    }
}

// MARK: - CPU load (public Mach API)

struct CPULoadSampler {
    private var previous: [[UInt32]]?

    /// Busy share of all cores since the last call. The first call only primes it.
    mutating func sample() -> (percent: Double?, cores: Int?) {
        guard let ticks = Self.ticks() else { return (nil, nil) }
        defer { previous = ticks }
        return (previous.flatMap { CPULoadMath.load(previous: $0, current: ticks) }, ticks.count)
    }

    /// Per core: user, system, idle, nice.
    private static func ticks() -> [[UInt32]]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        return (0..<Int(count)).map { core in
            [CPU_STATE_USER, CPU_STATE_SYSTEM, CPU_STATE_IDLE, CPU_STATE_NICE].map {
                UInt32(bitPattern: info[core * states + Int($0)])
            }
        }
    }
}

// MARK: - GPU energy (IOReport, private)

/// The GPU's energy counter from IOReport's "Energy Model" group. Two samples apart, the
/// difference over the time between them is the GPU's power. Checked on a Mac mini (M6),
/// macOS 27.2: the group holds "GPU Energy" (nJ) and PCIe channels; CPU energy isn't in it on
/// this chip, so the card uses the kernel's per-app billing for the CPU instead.
private final class GPUEnergySampler {
    private let api: IOReportAPI
    private let channels: CFMutableDictionary
    private let subscription: CFTypeRef
    private var last: (samples: CFDictionary, time: UInt64)?

    init?() {
        guard let api = IOReportAPI.shared,
              let group = api.copyChannelsInGroup("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let channels = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, group) else { return nil }
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = api.createSubscription(nil, channels, &subscribed, 0, nil)?.takeRetainedValue() else { return nil }
        subscribed?.release()
        self.api = api
        self.channels = channels
        self.subscription = subscription
        // Only worth keeping if this Mac reports a GPU channel at all.
        guard let first = api.createSamples(subscription, channels, nil)?.takeRetainedValue(),
              gpuEnergy(in: first) != nil else { return nil }
        last = (first, mach_continuous_time())
    }

    /// Watts since the previous call; nil on the first one.
    func sample() -> Double? {
        guard let samples = api.createSamples(subscription, channels, nil)?.takeRetainedValue() else { return nil }
        let now = mach_continuous_time()
        defer { last = (samples, now) }
        guard let last, let delta = api.createSamplesDelta(last.samples, samples, nil)?.takeRetainedValue(),
              let joules = gpuEnergy(in: delta) else { return nil }
        let seconds = Self.seconds(now - last.time)
        return seconds > 0.2 ? joules / seconds : nil
    }

    /// The GPU channel's value in joules. In a raw sample that's the running total; in a delta, the change.
    private func gpuEnergy(in samples: CFDictionary) -> Double? {
        guard let list = (samples as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return nil }
        for item in list {
            let channel = item as CFDictionary
            guard let name = api.channelName(channel)?.takeUnretainedValue() as String?, name.hasPrefix("GPU") else { continue }
            let unit = (api.unitLabel(channel)?.takeUnretainedValue() as String? ?? "").trimmingCharacters(in: .whitespaces)
            let value = Double(api.integerValue(channel, 0))
            switch unit {
            case "nJ": return value / 1e9
            case "uJ", "µJ": return value / 1e6
            case "mJ": return value / 1e3
            case "J": return value
            default: continue
            }
        }
        return nil
    }

    private static func seconds(_ ticks: UInt64) -> Double {
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return Double(ticks) * Double(base.numer) / Double(base.denom) / 1e9
    }
}

/// libIOReport's functions, looked up once.
private struct IOReportAPI {
    typealias CopyChannelsInGroup = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    typealias CreateSubscription = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary,
                                                   UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?, UInt64, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    typealias CreateSamples = @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias CreateSamplesDelta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias ChannelString = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias IntegerValue = @convention(c) (CFDictionary, Int32) -> Int64

    let copyChannelsInGroup: CopyChannelsInGroup
    let createSubscription: CreateSubscription
    let createSamples: CreateSamples
    let createSamplesDelta: CreateSamplesDelta
    let channelName: ChannelString
    let unitLabel: ChannelString
    let integerValue: IntegerValue

    static let shared: IOReportAPI? = {
        guard let lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY) else { return nil }
        func load<T>(_ name: String, as _: T.Type) -> T? {
            dlsym(lib, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let a = load("IOReportCopyChannelsInGroup", as: CopyChannelsInGroup.self),
              let b = load("IOReportCreateSubscription", as: CreateSubscription.self),
              let c = load("IOReportCreateSamples", as: CreateSamples.self),
              let d = load("IOReportCreateSamplesDelta", as: CreateSamplesDelta.self),
              let e = load("IOReportChannelGetChannelName", as: ChannelString.self),
              let f = load("IOReportChannelGetUnitLabel", as: ChannelString.self),
              let g = load("IOReportSimpleGetIntegerValue", as: IntegerValue.self) else { return nil }
        return IOReportAPI(copyChannelsInGroup: a, createSubscription: b, createSamples: c, createSamplesDelta: d,
                           channelName: e, unitLabel: f, integerValue: g)
    }()
}

// MARK: - Temperatures (HID event system, private)

/// The chip's die sensors ("PMU tdie…", "PMU2 tdie…") and the SSD's ("NAND CH0 temp"), which the
/// HID event system names, unlike the SMC's temperature keys. Checked on a Mac mini (M6), macOS 27.2:
/// 31 die sensors, one NAND sensor.
private final class TemperatureSensors {
    private let api: HIDAPI
    private let client: CFTypeRef
    private let chip: [CFTypeRef]
    private let ssd: [CFTypeRef]

    private static let temperatureEvent: Int64 = 15            // kIOHIDEventTypeTemperature
    private static let temperatureLevel: Int32 = 15 << 16      // its level field

    init?() {
        guard let api = HIDAPI.shared, let client = api.clientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        // Usage page 0xFF00 (Apple vendor), usage 5: temperature sensors.
        _ = api.setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        guard let services = api.copyServices(client)?.takeRetainedValue() as [CFTypeRef]? else { return nil }
        var chip: [CFTypeRef] = [], ssd: [CFTypeRef] = []
        for service in services {
            guard let name = api.copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String else { continue }
            if name.contains("tdie") { chip.append(service) }
            else if name.hasPrefix("NAND") { ssd.append(service) }
        }
        guard !chip.isEmpty || !ssd.isEmpty else { return nil }
        self.api = api
        self.client = client
        self.chip = chip
        self.ssd = ssd
    }

    func read() -> (chipMax: Double?, chipCount: Int, ssd: Double?) {
        let chipValues = chip.compactMap(value)
        return (chipValues.max(), chipValues.count, ssd.compactMap(value).max())
    }

    /// °C, or nil for a sensor that has no reading or an implausible one.
    private func value(_ service: CFTypeRef) -> Double? {
        guard let event = api.copyEvent(service, Self.temperatureEvent, 0, 0)?.takeRetainedValue() else { return nil }
        let c = api.floatValue(event, Self.temperatureLevel)
        return c > 0 && c < 130 ? c : nil
    }
}

/// The HID event system client functions (exported by IOKit, not in its headers), looked up once.
private struct HIDAPI {
    typealias ClientCreate = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    typealias SetMatching = @convention(c) (CFTypeRef, CFDictionary) -> Int32
    typealias CopyServices = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    typealias CopyProperty = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    typealias CopyEvent = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    typealias FloatValue = @convention(c) (CFTypeRef, Int32) -> Double

    let clientCreate: ClientCreate
    let setMatching: SetMatching
    let copyServices: CopyServices
    let copyProperty: CopyProperty
    let copyEvent: CopyEvent
    let floatValue: FloatValue

    static let shared: HIDAPI? = {
        guard let lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return nil }
        func load<T>(_ name: String, as _: T.Type) -> T? {
            dlsym(lib, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let a = load("IOHIDEventSystemClientCreate", as: ClientCreate.self),
              let b = load("IOHIDEventSystemClientSetMatching", as: SetMatching.self),
              let c = load("IOHIDEventSystemClientCopyServices", as: CopyServices.self),
              let d = load("IOHIDServiceClientCopyProperty", as: CopyProperty.self),
              let e = load("IOHIDServiceClientCopyEvent", as: CopyEvent.self),
              let f = load("IOHIDEventGetFloatValue", as: FloatValue.self) else { return nil }
        return HIDAPI(clientCreate: a, setMatching: b, copyServices: c, copyProperty: d, copyEvent: e, floatValue: f)
    }()
}
