import AppKit
import os

/// One place for everything that pauses and resumes the app with the Mac's power state.
///
/// Observes the workspace's sleep, wake, screen and session notifications (on
/// `NSWorkspace.shared.notificationCenter`; the default center never receives them). On any
/// "going away" event it tells the monitor to stop its timers and the panel to close, so a Mac with
/// its lid shut does no work. On the matching "back" event it resumes after a short random delay,
/// so a wake doesn't stampede the sensors the instant the lid opens.
@MainActor
final class PowerCoordinator {
    static let log = Logger(subsystem: "com.cjcombs.powerscope", category: "power")

    private let monitor: PowerMonitor
    private let hidePanel: () -> Void
    private var observers: [NSObjectProtocol] = []
    private var resumeWork: DispatchWorkItem?
    /// Which "away" reasons are in force. Resume only when the last one clears.
    private var away: Set<Reason> = []

    enum Reason: String { case systemSleep, screenSleep, sessionInactive }

    init(monitor: PowerMonitor, hidePanel: @escaping () -> Void) {
        self.monitor = monitor
        self.hidePanel = hidePanel
        let center = NSWorkspace.shared.notificationCenter
        func observe(_ name: Notification.Name, _ handler: @escaping @MainActor () -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handler() }
            })
        }
        observe(NSWorkspace.willSleepNotification) { [weak self] in self?.pause(.systemSleep) }
        observe(NSWorkspace.didWakeNotification) { [weak self] in self?.resume(.systemSleep) }
        observe(NSWorkspace.screensDidSleepNotification) { [weak self] in self?.pause(.screenSleep) }
        observe(NSWorkspace.screensDidWakeNotification) { [weak self] in self?.resume(.screenSleep) }
        observe(NSWorkspace.sessionDidResignActiveNotification) { [weak self] in self?.pause(.sessionInactive) }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in self?.resume(.sessionInactive) }
        // Low Power Mode and heat change the cadence, not the on/off state.
        observers.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { monitor.reconsiderCadence() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { monitor.reconsiderCadence() }
        })
    }

    private func pause(_ reason: Reason) {
        resumeWork?.cancel()
        resumeWork = nil
        let first = away.isEmpty
        away.insert(reason)
        Self.log.notice("pause: \(reason.rawValue, privacy: .public)")
        guard first else { return }
        hidePanel()
        monitor.pause()
    }

    private func resume(_ reason: Reason) {
        away.remove(reason)
        Self.log.notice("resume requested: \(reason.rawValue, privacy: .public), still away: \(self.away.count)")
        guard away.isEmpty, resumeWork == nil else { return }
        // 1–5 s, so every app on the Mac doesn't hit the sensors in the same instant after a wake.
        let delay = Double.random(in: 1...5)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.resumeWork = nil
                Self.log.notice("resume: after \(delay, format: .fixed(precision: 1)) s")
                self.monitor.resume()
            }
        }
        resumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
