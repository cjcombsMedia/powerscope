import AppKit
import Combine

/// The menu bar item: a custom battery glyph (not a template image) and an optional percentage.
@MainActor
final class StatusItemController {
    var onClick: ((_ slowMotion: Bool) -> Void)?
    var onRightClick: (() -> Void)?

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let monitor: PowerMonitor
    private let settings: AppSettings
    private var subscriptions = Set<AnyCancellable>()
    private var appearanceObservation: NSKeyValueObservation?
    private var lastKey: String?

    init(monitor: PowerMonitor, settings: AppSettings) {
        self.monitor = monitor
        self.settings = settings
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        monitor.$reading.sink { [weak self] reading in self?.render(reading) }.store(in: &subscriptions)
        // objectWillChange fires before the new value lands; render on the next turn.
        settings.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.render() } }
        }.store(in: &subscriptions)
        // The menu bar flips between light and dark with the wallpaper, independent of the app.
        appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.render(force: true) } }
        }
    }

    /// The status item's frame in screen coordinates, if it's on a screen.
    func frame() -> NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard NSScreen.screens.contains(where: { $0.frame.intersects(rect) }) else { return nil }
        return rect
    }

    func popUp(_ menu: NSMenu) {
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func render(_ reading: PowerSnapshot? = nil, force: Bool = false) {
        guard let button = statusItem.button else { return }
        let r = reading ?? monitor.reading
        let percent = r.hasBattery ? r.chargePercent : nil
        let overlay: BatteryGlyph.Overlay = switch r.state {
        case .charging: .bolt
        case .holding, .full, .drainingOnAdapter: .plug
        case .onBattery, .noBattery, .unknown: .none
        }
        let level = settings.colors.level(for: percent ?? 100)
        let appearance = button.effectiveAppearance
        let showText = settings.showPercentage && percent != nil

        // Skip redrawing when nothing visible changed (most polls).
        let key = "\(percent.map { Int($0.rounded()) } ?? -1)|\(overlay)|\(level)|\(showText)|\(appearance.name.rawValue)"
        if key != lastKey || force {
            lastKey = key
            button.image = BatteryGlyph.image(percent: percent, fill: level.nsColor, overlay: overlay, appearance: appearance)
            if showText, let percent {
                button.attributedTitle = NSAttributedString(string: "\(Int(percent.rounded()))%", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                    .baselineOffset: 0.5,
                ])
                button.imagePosition = .imageTrailing
            } else {
                button.title = ""
                button.imagePosition = .imageOnly
            }
        }
        let summary = Self.summary(r)
        button.toolTip = "PowerScope: \(summary)"
        button.setAccessibilityLabel("Battery \(percent.map { "\(Int($0.rounded())) percent" } ?? "unknown"), \(summary)")
    }

    static func summary(_ r: PowerSnapshot) -> String {
        switch r.state {
        case .charging: "Charging"
        case .holding: "Plugged in, not charging"
        case .full: "Fully charged"
        case .drainingOnAdapter: "Plugged in, battery draining"
        case .onBattery: "On battery"
        case .noBattery: "No battery"
        case .unknown: "Reading…"
        }
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            onRightClick?()
        } else {
            // Shift-click plays the genie in slow motion, like the Dock.
            onClick?(event?.modifierFlags.contains(.shift) == true)
        }
    }
}
