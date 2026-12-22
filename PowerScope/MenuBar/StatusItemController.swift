import AppKit
import Combine

/// The menu bar item: a custom battery glyph (not a template image) and an optional percentage.
@MainActor
final class StatusItemController {
    var onClick: ((_ slowMotion: Bool) -> Void)?
    var onRightClick: (() -> Void)?
    /// Set by PowerCoordinator while the screens are off or the Mac is asleep: no drawing.
    /// Anything that arrives meanwhile is drawn once on resume.
    var isPaused = false {
        didSet { if !isPaused, needsRender { render() } }
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let monitor: PowerMonitor
    private let settings: AppSettings
    private var subscriptions = Set<AnyCancellable>()
    private var appearanceObservation: NSKeyValueObservation?
    private var lastKey: String?
    private var lastSummary: String?
    private var needsRender = false
    /// Rendered glyphs by their key. A handful of states repeat all day; drawing one costs three
    /// bitmap passes, so each is drawn once.
    private var glyphCache: [String: NSImage] = [:]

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
        // No forced redraw here: setting the image makes the button report its appearance again,
        // so forcing looped forever (~95% CPU at idle). The redraw key includes the appearance,
        // so a real light/dark change still redraws.
        appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.render() } }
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

    private func render(_ reading: PowerSnapshot? = nil) {
        guard !isPaused else {
            needsRender = true
            return
        }
        needsRender = false
        guard let button = statusItem.button else { return }
        let r = reading ?? monitor.reading
        if r.isDesktop {
            renderDesktop(r, button: button)
            return
        }
        let percent = r.hasBattery ? r.chargePercent : nil
        let overlay: BatteryGlyph.Overlay = switch r.state {
        case .charging: .bolt
        case .holding, .full, .drainingOnAdapter: .plug
        case .onBattery, .noBattery, .unknown: .none
        }
        let level = settings.colors.level(for: percent ?? 100)
        let appearance = button.effectiveAppearance
        let showText = settings.showPercentage && percent != nil
        let limited = r.hasBattery && r.limits.current != nil

        // Skip redrawing when nothing visible changed (most polls).
        let key = "\(percent.map { Int($0.rounded()) } ?? -1)|\(overlay)|\(level)|\(showText)|\(limited)|\(appearance.name.rawValue)"
        if key != lastKey {
            lastKey = key
            let image: NSImage
            if let cached = glyphCache[key] {
                image = cached
            } else {
                // The percentage is part of the image, so it can't drift from the battery (see BatteryGlyph).
                let label = showText ? percent.map { "\(Int($0.rounded()))%" } : nil
                image = BatteryGlyph.image(percent: percent, fill: level.nsColor, overlay: overlay, label: label,
                                           limited: limited, appearance: appearance)
                if glyphCache.count >= 64 { glyphCache.removeAll() }
                glyphCache[key] = image
            }
            button.image = image
            button.title = ""
            button.imagePosition = .imageOnly
        }
        let summary = Self.summary(r)
        let spoken = "Battery \(percent.map { "\(Int($0.rounded())) percent" } ?? "unknown"), \(summary)"
        if spoken != lastSummary {
            lastSummary = spoken
            button.toolTip = "\(Brand.name): \(summary)"
            button.setAccessibilityLabel(spoken)
        }
    }

    /// No battery: a ring-and-bolt glyph and the whole Mac's watts, rounded to whole watts so the
    /// image only changes when the number people see does.
    private func renderDesktop(_ r: PowerSnapshot, button: NSStatusBarButton) {
        let watts = r.systemLoadW.map { Int($0.rounded()) }
        let showText = settings.showPercentage && watts != nil
        let appearance = button.effectiveAppearance
        let key = "desktop|\(showText ? watts ?? -1 : -1)|\(appearance.name.rawValue)"
        if key != lastKey {
            lastKey = key
            let image: NSImage
            if let cached = glyphCache[key] {
                image = cached
            } else {
                image = BatteryGlyph.desktopImage(label: showText ? watts.map { "\($0) W" } : nil, appearance: appearance)
                if glyphCache.count >= 64 { glyphCache.removeAll() }
                glyphCache[key] = image
            }
            button.image = image
            button.title = ""
            button.imagePosition = .imageOnly
        }
        let summary = watts.map { "Using \($0) W" } ?? "Power draw unknown"
        if summary != lastSummary {
            lastSummary = summary
            button.toolTip = "\(Brand.name): \(summary)"
            button.setAccessibilityLabel("\(Brand.name), \(watts.map { "using \($0) watts" } ?? "power draw unknown")")
        }
    }

    static func summary(_ r: PowerSnapshot) -> String {
        guard r.hasBattery, let limit = r.limits.current else { return stateSummary(r) }
        if r.isHoldingAtLimit { return "Holding at the \(limit)% charge limit" }
        if r.isDrainingToLimit { return "Plugged in, easing down to the \(limit)% charge limit" }
        return "\(stateSummary(r)), charge limit \(limit)%"
    }

    private static func stateSummary(_ r: PowerSnapshot) -> String {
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
