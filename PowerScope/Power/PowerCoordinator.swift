import AppKit
import os

/// How much PowerScope may do right now, from nothing to full speed.
enum PowerPhase: Int, Comparable, CustomStringConvertible {
    /// The Mac is going to sleep, or is asleep: no timers, no notification sources, no SMC connection.
    case asleep
    /// The screens are off or another user's session is in front. Nobody can see PowerScope,
    /// so it reads nothing and draws nothing.
    case hidden
    /// Card closed. The menu bar only needs the charge %, the state and the overlay: slow poll.
    case menuBar
    /// Card open: polls at the interval chosen in Settings.
    case card

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var description: String {
        switch self {
        case .asleep: "asleep"
        case .hidden: "hidden"
        case .menuBar: "menu bar"
        case .card: "card"
        }
    }
}

/// The one place PowerScope pauses and resumes. It listens for sleep, wake, screen sleep, user
/// switching, heat and Low Power Mode, works out the phase, and tells each part what to do.
/// A new feature that runs work in the background takes its cue from here.
@MainActor
final class PowerCoordinator {
    static let log = Logger(subsystem: "com.cjcombs.powerscope", category: "power")

    private let monitor: PowerMonitor
    private let statusItem: StatusItemController
    private let panel: PanelController

    // What's true about the Mac and the user right now.
    private var systemAsleep = false
    private var screensAsleep = false
    private var sessionActive = true
    private var cardShown = false
    private var constrained = false

    private(set) var phase: PowerPhase = .hidden
    private var appliedConstrained = false
    private var started = false
    private var applied = false
    private var sleptAt: Date?
    private var pendingWake: DispatchWorkItem?
    private var pendingRetry: DispatchWorkItem?
    private var retryCount = 0
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(monitor: PowerMonitor, statusItem: StatusItemController, panel: PanelController) {
        self.monitor = monitor
        self.statusItem = statusItem
        self.panel = panel
        panel.onVisibilityChange = { [weak self] shown, reason in
            self?.cardShown = shown
            self?.update(reason)
        }
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { $0.systemWillSleep() }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.systemDidWake() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.screens(asleep: true) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.screens(asleep: false) }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.session(active: false) }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.session(active: true) }
        observe(.default, ProcessInfo.thermalStateDidChangeNotification) { $0.loadChanged() }
        observe(.default, .NSProcessInfoPowerStateDidChange) { $0.loadChanged() }
        constrained = Self.isConstrained()
        // A session that's switched out at launch is announced before didFinishLaunching, so ask.
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        sessionActive = session?[kCGSessionOnConsoleKey as String] as? Bool ?? true
        started = true
        update("launch")
    }

    /// The user clicked the menu bar icon, so the Mac is awake and on screen whatever we last heard.
    /// Covers a wake or screen wake notification that never arrived.
    func userIsHere() {
        guard phase <= .hidden else { return }
        Self.log.notice("User clicked while \(self.phase.description, privacy: .public); resuming now")
        pendingWake?.cancel()
        pendingWake = nil
        systemAsleep = false
        screensAsleep = false
        sessionActive = true
        update("user clicked the menu bar icon")
    }

    // MARK: Events

    private func systemWillSleep() {
        // Must return quickly: the system waits for will-sleep observers (up to 30 s).
        pendingWake?.cancel()
        pendingWake = nil
        systemAsleep = true
        sleptAt = Date()
        update("system will sleep")
    }

    private func systemDidWake() {
        // Wall-clock time, which keeps counting through sleep (uptime and DispatchTime don't).
        let slept = sleptAt.map { Date().timeIntervalSince($0) }
        sleptAt = nil
        scheduleWake(note: slept.map { "after \(Self.duration($0)) asleep" } ?? "with no will-sleep seen")
    }

    /// Resume after a random 1–5 s, so PowerScope isn't one of the many apps all waking at once.
    private func scheduleWake(note: String) {
        pendingWake?.cancel()
        let delay = Double.random(in: 1...5)
        Self.log.notice("System woke \(note, privacy: .public); resuming in \(delay, format: .fixed(precision: 1), privacy: .public) s")
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingWake = nil
                self.systemAsleep = false
                self.update("system woke")
            }
        }
        pendingWake = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func screens(asleep: Bool) {
        screensAsleep = asleep
        // Screens woke but no did-wake came (sleep was cut short): wake the same way.
        if !asleep, systemAsleep, pendingWake == nil {
            scheduleWake(note: "(screens woke first)")
            return
        }
        update(asleep ? "screens slept" : "screens woke")
    }

    private func session(active: Bool) {
        sessionActive = active
        update(active ? "user session became active" : "user session switched out")
    }

    private func loadChanged() {
        constrained = Self.isConstrained()
        let thermal = Self.thermalName(ProcessInfo.processInfo.thermalState)
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        update("thermal \(thermal), Low Power Mode \(lowPower ? "on" : "off")")
    }

    // MARK: Phase

    private func update(_ reason: String) {
        guard started else { return }
        let target: PowerPhase = if systemAsleep { .asleep }
            else if screensAsleep || !sessionActive { .hidden }
            else if cardShown { .card }
            else { .menuBar }
        guard !applied || target != phase || constrained != appliedConstrained else { return }

        let from = applied ? phase.description : "not running"
        let verb = !applied ? "start" : target < phase ? "pause" : target > phase ? "resume" : "adjust"
        phase = target
        appliedConstrained = constrained
        applied = true
        Self.log.notice("""
            \(verb, privacy: .public): \(from, privacy: .public) → \(target.description, privacy: .public) \
            (\(reason, privacy: .public))\(self.constrained ? ", shedding load" : "", privacy: .public)
            """)

        if target <= .hidden {
            pendingRetry?.cancel()
            pendingRetry = nil
            retryCount = 0
            cardShown = false
            panel.closeNow(reason: reason)        // stops the card's TimelineViews and event monitors
            statusItem.isPaused = true
        } else {
            statusItem.isPaused = false
        }
        let healthy = monitor.apply(target, constrained: constrained)
        if healthy {
            retryCount = 0
        } else {
            scheduleRetry()
        }
    }

    /// A notification source couldn't be set up (seen only right after wake, if at all). Try again
    /// with backoff: 2, 4, 8 … 60 s. The poll keeps the reading fresh meanwhile.
    private func scheduleRetry() {
        guard pendingRetry == nil, phase >= .menuBar else { return }
        let delay = min(60, 2 * pow(2, Double(retryCount)))
        retryCount += 1
        Self.log.error("Couldn't set up power notifications; retry \(self.retryCount, privacy: .public) in \(Int(delay), privacy: .public) s")
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingRetry = nil
                guard self.phase >= .menuBar else { return }
                if self.monitor.apply(self.phase, constrained: self.constrained) {
                    Self.log.notice("resume: power notifications set up on retry \(self.retryCount, privacy: .public)")
                    self.retryCount = 0
                } else {
                    self.scheduleRetry()
                }
            }
        }
        pendingRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    #if DEBUG
    /// `PowerScope --simulate-sleep`: posts screen sleep, will-sleep, did-wake and screen wake to this
    /// process's own workspace center, 3 s apart, so the pause/resume order can be read in the log
    /// without sleeping the Mac.
    func simulateSleepIfRequested() {
        guard CommandLine.arguments.contains("--simulate-sleep") else { return }
        let steps: [Notification.Name] = [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                                          NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification]
        for (i, name) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3 * Double(i + 1)) {
                Self.log.notice("simulate: posting \(name.rawValue, privacy: .public)")
                NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared)
            }
        }
    }
    #endif

    // MARK: Helpers

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ handler: @escaping (PowerCoordinator) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self)
            }
        }
        observers.append((center, token))
    }

    private static func isConstrained() -> Bool {
        let info = ProcessInfo.processInfo
        return [.serious, .critical].contains(info.thermalState) || info.isLowPowerModeEnabled
    }

    private static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        if s < 120 { return "\(s) s" }
        if s < 7200 { return "\(s / 60) min" }
        return "\(s / 3600) h \(s % 3600 / 60) min"
    }
}
