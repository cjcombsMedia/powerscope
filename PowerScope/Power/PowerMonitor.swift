import Foundation
import Combine

/// Keeps the current reading fresh: an IOPS notification for plug/unplug and state changes,
/// plus a poll of the battery's IORegistry entry and the SMC for live telemetry.
///
/// PowerCoordinator decides how often (`apply(_:constrained:)`): the interval from Settings while
/// the card is open, every 10 s for the menu bar alone, and nothing at all while the screens are
/// off or the Mac is asleep.
@MainActor
final class PowerMonitor: ObservableObject {
    static let historyWindow: TimeInterval = 300
    /// Weight of a new reading in the displayed watts. Telemetry is noisy; this keeps numbers calm.
    static let smoothing = 0.5
    /// Card closed: the menu bar's percentage and overlay don't need more than this.
    static let menuBarInterval: TimeInterval = 10
    /// Too hot, or Low Power Mode: the slowest each phase will go.
    static let constrainedMenuBarInterval: TimeInterval = 60
    static let constrainedCardInterval: TimeInterval = 5

    /// What the UI shows: the latest reading with its watts smoothed.
    @Published private(set) var reading = PowerSnapshot.empty
    /// Raw incoming and system watts for the last five minutes, oldest first.
    @Published private(set) var history: [PowerSample] = []
    /// Goes up by one per reading, so the UI can show each one arrive.
    @Published private(set) var sampleCount = 0
    /// Which apps are using the most power. Samples only in the `.card` phase.
    let energy = EnergyMeter()
    /// GPU, CPU, fan and temperatures for a desktop Mac's card. Samples only in the `.card` phase.
    private let desktop = DesktopSampler()

    private let settings: AppSettings
    private var phase: PowerPhase = .hidden
    private var constrained = false
    private var timer: Timer?
    private var timerInterval: TimeInterval?
    private var followUps: [Timer] = []
    private var changeObserver: AnyObject?
    private var portObserver: AnyObject?
    private var refreshQueued = false
    private var intervalObserver: AnyCancellable?
    private var liveBattery = LiveBatteryCheck()
    private var accessories = AccessoryTracker()
    /// Set when the Mac goes to sleep; the next resume starts the battery check and device rows over.
    private var resetOnResume = false
    /// The next reading is shown as is, not eased from one taken before a pause.
    private var freshStart = true

    init(settings: AppSettings) {
        self.settings = settings
        intervalObserver = settings.$pollInterval.removeDuplicates().dropFirst().sink { [weak self] _ in
            // Published fires before the property changes; reschedule once it has.
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = self?.reschedule() } }
        }
    }

    /// Called only by PowerCoordinator. Returns false if a notification source couldn't be set up.
    @discardableResult
    func apply(_ newPhase: PowerPhase, constrained: Bool) -> Bool {
        let from = phase
        phase = newPhase
        self.constrained = constrained
        if newPhase == .card { energy.start() } else { energy.stop() }
        if newPhase != .card, from == .card { desktop.stop() }

        guard newPhase >= .menuBar else {
            if from >= .menuBar {
                stopAll()
                PowerCoordinator.log.notice(
                    "monitor stopped: poll, follow-ups, IOPS source, port notifications, SMC (\(self.sampleCount, privacy: .public) readings so far)")
            }
            if newPhase == .asleep { resetOnResume = true }
            return true
        }

        var cleared = ""
        if from <= .hidden, sampleCount > 0 {
            // Back from a pause of unknown length: what was learned before may no longer hold.
            if resetOnResume {
                liveBattery = LiveBatteryCheck()
                accessories = AccessoryTracker()
                resetOnResume = false
                cleared = "; battery check, device rows and history reset"
            } else {
                cleared = "; history reset"
            }
            history = []
            freshStart = true
        }
        if changeObserver == nil {
            changeObserver = PowerReader.observeChanges { [weak self] in
                MainActor.assumeIsolated { self?.somethingChanged() }
            }
        }
        if portObserver == nil {
            portObserver = PowerReader.observePortChanges { [weak self] in
                MainActor.assumeIsolated { self?.somethingChanged() }
            }
        }
        let rescheduled = reschedule()
        if from <= .hidden { refresh() }
        if rescheduled || from <= .hidden {
            PowerCoordinator.log.notice(
                "monitor running: every \(Int(self.pollInterval), privacy: .public) s\(cleared, privacy: .public) (\(self.sampleCount, privacy: .public) readings so far)")
        }
        return changeObserver != nil && portObserver != nil
    }

    func refresh() {
        guard phase >= .menuBar else { return }
        var raw = PowerReader.read()
        // A desktop's card replaces the battery with these; the menu bar only needs the watts.
        if !raw.hasBattery, phase == .card { raw.desktop = desktop.sample() }
        ingest(raw)
    }

    /// Nothing left running: no timers, no notification sources, no SMC connection.
    private func stopAll() {
        timer?.invalidate()
        timer = nil
        timerInterval = nil
        followUps.forEach { $0.invalidate() }
        followUps = []
        refreshQueued = false
        changeObserver = nil      // their deinit removes the run loop source / destroys the port
        portObserver = nil
        desktop.stop()
        PowerReader.releaseHardware()
    }

    /// A charger or device was plugged in or pulled out. One plug sends a burst of notifications
    /// (USB-PD, USB data, power source, the device), so they're coalesced into one read right away.
    /// A few more reads follow while USB-PD settles and the device's draw ramps up, instead of
    /// waiting for the next poll.
    private func somethingChanged() {
        guard !refreshQueued, phase >= .menuBar else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.refreshQueued else { return }
                self.refreshQueued = false
                let wasExternal = self.reading.externalConnected
                self.refresh()
                // Card closed: macOS also sends these when it refreshes the battery's numbers (about
                // once a minute). Only a charger going on or off changes what the menu bar shows next.
                let plugged = self.reading.externalConnected != wasExternal
                guard self.phase == .card || plugged else { return }
                self.followUps.forEach { $0.invalidate() }
                self.followUps = self.followUpDelays.map { delay in
                    let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                        MainActor.assumeIsolated { self?.refresh() }
                    }
                    timer.tolerance = delay * 0.1
                    RunLoop.main.add(timer, forMode: .common)
                    return timer
                }
            }
        }
    }

    /// Dense at first while the card is open: a device's USB connection and power draw show up
    /// within a second or two. The menu bar only needs the state to settle.
    private var followUpDelays: [TimeInterval] {
        switch (phase, constrained) {
        case (.card, false): [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0]
        case (.card, true): [0.5, 1.5, 3.0]
        case (.menuBar, false): [1.0, 3.0]
        case (.menuBar, true): [2.0]
        case (.hidden, _), (.asleep, _): []
        }
    }

    private var pollInterval: TimeInterval {
        switch phase {
        case .card: constrained ? max(settings.pollInterval, Self.constrainedCardInterval) : settings.pollInterval
        case .menuBar: constrained ? Self.constrainedMenuBarInterval : Self.menuBarInterval
        case .hidden, .asleep: 0
        }
    }

    /// Returns true if the poll interval changed.
    @discardableResult
    private func reschedule() -> Bool {
        guard phase >= .menuBar else { return false }
        let interval = pollInterval
        guard interval != timerInterval else { return false }
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // The card shows each reading land, so keep it close; the menu bar can slip more.
        timer.tolerance = interval * (phase == .card ? 0.1 : 0.25)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        timerInterval = interval
        return true
    }

    private func ingest(_ raw: PowerSnapshot) {
        let new = accessories.stabilize(liveBattery.combine(raw))
        sampleCount += 1
        // Debug level: kept only while someone streams it (`log stream --level debug`), to time the poll.
        PowerCoordinator.log.debug("reading \(self.sampleCount, privacy: .public)")
        var shown = new
        let old = reading
        // A plug or unplug is a real step. Show it at once instead of easing into it.
        if !freshStart, old.date != .distantPast, old.externalConnected == new.externalConnected {
            shown.incomingW = Self.ease(old.incomingW, new.incomingW)
            shown.systemLoadW = Self.ease(old.systemLoadW, new.systemLoadW)
            shown.batteryW = Self.ease(old.batteryW, new.batteryW)
            if let gpu = new.desktop?.gpuW {
                shown.desktop?.gpuW = Self.ease(old.desktop?.gpuW, gpu)
            }
        }
        freshStart = false
        reading = shown
        history.append(PowerSample(date: new.date, incomingW: new.incomingW, systemLoadW: new.systemLoadW,
                                   gpuW: new.desktop?.gpuW))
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
