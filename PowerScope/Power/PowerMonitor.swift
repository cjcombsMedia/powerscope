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

    private let settings: AppSettings
    private var timer: Timer?
    private var followUp: Timer?
    private var changeObserver: AnyObject?
    private var intervalObserver: AnyCancellable?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func start() {
        changeObserver = PowerReader.observeChanges { [weak self] in
            MainActor.assumeIsolated { self?.powerSourceChanged() }
        }
        intervalObserver = settings.$pollInterval.removeDuplicates().sink { [weak self] interval in
            self?.schedule(every: interval)
        }
        refresh()
    }

    func refresh() {
        apply(PowerReader.read())
    }

    private func powerSourceChanged() {
        refresh()
        // Telemetry trails the plug event by a second or so. Read again once it has caught up.
        followUp?.invalidate()
        followUp = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func schedule(every interval: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func apply(_ new: PowerSnapshot) {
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
