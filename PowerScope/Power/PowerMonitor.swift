import Foundation
import Combine

/// Keeps the current reading fresh: an IOPS notification for plug/unplug and state changes,
/// plus a poll of the battery's IORegistry entry (every 2 s by default) for live telemetry.
@MainActor
final class PowerMonitor: ObservableObject {
    static let historyWindow: TimeInterval = 300
    /// Weight of a new reading in the displayed watts. Telemetry is noisy; this keeps numbers calm.
    static let smoothing = 0.5

    /// What the UI shows: the latest reading with its watts smoothed.
    @Published private(set) var reading = PowerSnapshot.empty
    /// Raw incoming and system watts for the last five minutes, oldest first.
    @Published private(set) var history: [PowerSample] = []
    /// Goes up by one per reading, so the UI can show each one arrive.
    @Published private(set) var sampleCount = 0

    private let settings: AppSettings
    private var timer: Timer?
    private var followUps: [Timer] = []
    private var changeObserver: AnyObject?
    private var portObserver: AnyObject?
    private var refreshQueued = false
    private var intervalObserver: AnyCancellable?
    private var liveBattery = LiveBatteryCheck()
    private var accessories = AccessoryTracker()

    init(settings: AppSettings) {
        self.settings = settings
    }

    func start() {
        changeObserver = PowerReader.observeChanges { [weak self] in
            MainActor.assumeIsolated { self?.somethingChanged() }
        }
        portObserver = PowerReader.observePortChanges { [weak self] in
            MainActor.assumeIsolated { self?.somethingChanged() }
        }
        intervalObserver = settings.$pollInterval.removeDuplicates().sink { [weak self] interval in
            self?.schedule(every: interval)
        }
        refresh()
    }

    func refresh() {
        apply(PowerReader.read())
    }

    /// A charger or device was plugged in or pulled out. One plug sends a burst of notifications
    /// (USB-PD, USB data, power source, the device), so they're coalesced into one read right away.
    /// A few more reads follow while USB-PD settles and the device's draw ramps up, instead of
    /// waiting for the next poll.
    private func somethingChanged() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshQueued = false
                self.refresh()
                self.followUps.forEach { $0.invalidate() }
                self.followUps = Self.followUpDelays.map { delay in
                    Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                        MainActor.assumeIsolated { self?.refresh() }
                    }
                }
            }
        }
    }

    /// Dense at first: a device's USB connection and power draw show up within a second or two.
    static let followUpDelays: [TimeInterval] = [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0]

    private func schedule(every interval: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func apply(_ raw: PowerSnapshot) {
        let new = accessories.stabilize(liveBattery.combine(raw))
        sampleCount += 1
        var shown = new
        let old = reading
        // A plug or unplug is a real step. Show it at once instead of easing into it.
        if old.date != .distantPast, old.externalConnected == new.externalConnected {
            shown.incomingW = Self.ease(old.incomingW, new.incomingW)
            shown.systemLoadW = Self.ease(old.systemLoadW, new.systemLoadW)
            shown.batteryW = Self.ease(old.batteryW, new.batteryW)
        }
        reading = shown
        history.append(PowerSample(date: new.date, incomingW: new.incomingW, systemLoadW: new.systemLoadW))
        if let first = history.first, new.date.timeIntervalSince(first.date) > Self.historyWindow {
            history.removeAll { new.date.timeIntervalSince($0.date) > Self.historyWindow }
        }
    }

    private static func ease(_ old: Double?, _ new: Double?) -> Double? {
        guard let new else { return nil }
        guard let old else { return new }
        return old + (new - old) * smoothing
    }

    #if DEBUG
    func debugApply(_ snapshot: PowerSnapshot, history: [PowerSample]) {
        reading = snapshot
        self.history = history
    }
    #endif
}

/// Swaps the once-a-minute registry watts for the SMC's once-a-second ones.
///
/// Incoming comes straight from the SMC. Its battery power has no documented sign, so it's checked
/// against the registry: on battery the battery must be discharging, and at each registry refresh
/// the two readings must agree in sign and roughly in size. Until a check passes, the SMC's sign is
/// assumed to match the registry's (+ charging); if the sizes disagree, the registry's battery watts
/// are kept. System is incoming minus battery, the registry's own definition, so the flow adds up.
struct LiveBatteryCheck {
    private var sign: Double = 1
    private var trusted = true
    private var lastRefresh: Date?

    mutating func combine(_ s: PowerSnapshot) -> PowerSnapshot {
        guard let live = s.live else { return s }
        var out = s
        if let raw = live.battery {
            if s.externalConnected == false, abs(raw) > 0.5 {
                sign = raw < 0 ? 1 : -1
            } else if s.telemetryDate != lastRefresh, let registry = s.batteryW, abs(registry) > 1, abs(raw) > 1 {
                sign = (registry > 0) == (raw > 0) ? 1 : -1
                trusted = abs(abs(raw) - abs(registry)) <= max(2, 0.3 * abs(registry))
            }
            if trusted { out.batteryW = raw * sign }
        }
        lastRefresh = s.telemetryDate
        out.incomingW = s.externalConnected == false ? 0 : live.incoming
        if let inW = out.incomingW, let batteryW = out.batteryW {
            out.systemLoadW = max(0, inW - batteryW)
        }
        out.isLive = true
        return out
    }
}

/// Keeps the "devices the Mac is powering" rows steady while a device negotiates. A phone's USB
/// connection can drop and return, and its draw can dip to zero, in the first seconds after it's
/// plugged in. A row appears once there's evidence (watts or USB data), then stays, with its
/// name, for as long as the port stays connected. Pulling the cable removes it at once.
struct AccessoryTracker {
    private var seen: [Int: (since: Date, name: String?)] = [:]

    mutating func stabilize(_ s: PowerSnapshot) -> PowerSnapshot {
        var out = s
        var next: [Int: (since: Date, name: String?)] = [:]
        out.accessoryOutputs = s.accessoryOutputs.compactMap { row in
            let known = seen[row.id]
            guard row.confirmed || known != nil else { return nil }
            var row = row
            row.deviceName = row.deviceName ?? known?.name
            row.connectedSince = known?.since ?? s.date
            next[row.id] = (row.connectedSince ?? s.date, row.deviceName)
            return row
        }
        seen = next
        return out
    }
}
