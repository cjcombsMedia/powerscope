import UIKit
import Combine

/// Keeps the iPhone's reading fresh while the app is open: UIDevice and ProcessInfo notifications
/// for plug/unplug, level, Low Power Mode and heat, plus a 2 s poll for time estimates and the charger.
@MainActor
final class PhoneMonitor: ObservableObject {
    static let historyWindow: TimeInterval = 2 * 3600
    static let pollInterval: TimeInterval = 2

    @Published private(set) var reading = PhoneReading()
    /// Charge over this session, oldest first. Only recorded while the app is open.
    @Published private(set) var history: [ChargeSample] = []
    @Published private(set) var sampleCount = 0

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    func start() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            UIDevice.batteryStateDidChangeNotification, UIDevice.batteryLevelDidChangeNotification,
            .NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
            UIApplication.didBecomeActiveNotification,
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        let new = PhonePowerReader.read()
        reading = new
        sampleCount += 1
        guard let percent = new.percent else { return }
        // A point when the charge or the plug changes, and at least every 30 s for the chart.
        if let last = history.last, last.percent == percent, last.charging == (new.isCharging == true),
           new.date.timeIntervalSince(last.date) < 30 {
            return
        }
        history.append(ChargeSample(date: new.date, percent: percent, charging: new.isCharging == true))
        history.removeAll { new.date.timeIntervalSince($0.date) > Self.historyWindow }
    }

    /// Percent per hour since the charge last started or stopped, measured from the history.
    /// Needs at least a 2% change over 2 minutes, so a single 1% step doesn't read as a rate.
    var ratePerHour: Double? {
        guard let last = history.last else { return nil }
        let run = history.reversed().prefix { $0.charging == last.charging }
        guard let first = run.last else { return nil }
        let hours = last.date.timeIntervalSince(first.date) / 3600
        let change = last.percent - first.percent
        guard hours >= 2.0 / 60, abs(change) >= 2 else { return nil }
        return change / hours
    }
}

struct ChargeSample: Equatable {
    let date: Date
    let percent: Double
    let charging: Bool
}
