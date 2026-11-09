import AppKit
import SwiftUI

/// Borderless, non-activating, visible on every Space and over full-screen apps. It can become
/// key (so Escape reaches it) without making PowerScope the active app.
final class StatusPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true             // follows the card's vibrancy shape; the genie snapshot draws its own
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    // Its shadow margin may tuck under the menu bar; keep it exactly where it's placed.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class PanelHostingView: NSHostingView<CardView> {
    required init(rootView: CardView) {
        super.init(rootView: rootView)
    }

    @MainActor required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The live card: real behind-window vibrancy, cut to the card's rounded shape, under the SwiftUI content.
/// (Vibrancy can't be snapshotted, so the genie uses a `CardView(snapshot: true)` rendering instead.)
final class CardContainerView: NSView {
    let host: PanelHostingView
    private let effect = NSVisualEffectView()

    init(host: PanelHostingView) {
        self.host = host
        super.init(frame: .zero)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.mask(radius: CardView.cornerRadius)
        addSubview(effect)
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        host.frame = bounds
        let i = CardView.insets
        effect.frame = NSRect(x: i.leading, y: i.bottom, width: max(0, bounds.width - i.leading - i.trailing),
                              height: max(0, bounds.height - i.top - i.bottom))
    }

    /// A stretchable mask with the same continuous corners SwiftUI draws.
    private static func mask(radius r: CGFloat) -> NSImage {
        let cap = ceil(r * 1.3)
        let side = cap * 2 + 2
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(RoundedRectangle(cornerRadius: r, style: .continuous).path(in: rect).cgPath)
            ctx.setFillColor(.black)
            ctx.fillPath()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        image.resizingMode = .stretch
        return image
    }
}

/// Owns the pop-out: placement under the menu bar icon, genie (or spring) in and out, and dismissal
/// on Escape or a click elsewhere. The SwiftUI view only exists while the panel is on screen.
@MainActor
final class PanelController {
    private let monitor: PowerMonitor
    private let settings: AppSettings
    private let model = PanelModel()
    private let statusItemFrame: () -> NSRect?
    private let genie = GenieAnimator()
    private lazy var panel: StatusPanel = {
        let panel = StatusPanel()
        panel.onCancel = { [weak self] in self?.hide() }
        // Covered (screen saver, lock screen): nobody sees the live card, so close it.
        self.occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.occlusionChanged() }
        }
        return panel
    }()
    private var occlusionObserver: NSObjectProtocol?
    private var container: CardContainerView?

    private var wantsShown = false      // the requested state
    private var onScreen = false        // the state the screen is in (or animating toward)
    private var animating = false
    private var slowMotion = false
    private var openToSettings = false
    private var contentHeight: CGFloat = 0
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var outsideDismissAt = Date.distantPast

    init(monitor: PowerMonitor, settings: AppSettings, statusItemFrame: @escaping () -> NSRect?) {
        self.monitor = monitor
        self.settings = settings
        self.statusItemFrame = statusItemFrame
    }

    var isShown: Bool { wantsShown }

    /// Tells PowerCoordinator when the card is wanted on screen or not, with a reason for the log.
    var onVisibilityChange: ((_ shown: Bool, _ reason: String) -> Void)?

    func toggle(slow: Bool = false) {
        // If the press on the menu bar icon already closed the panel through the outside-click
        // monitor, this release belongs to that same click; don't reopen.
        if !wantsShown && Date().timeIntervalSince(outsideDismissAt) < 0.5 { return }
        wantsShown ? hide(slow: slow) : show(slow: slow)
    }

    func show(slow: Bool = false, settingsPage: Bool = false) {
        if settingsPage {
            if onScreen && !animating {
                withAnimation(.easeInOut(duration: 0.25)) { model.showSettings = true }
            } else {
                openToSettings = true
            }
        }
        let was = wantsShown
        wantsShown = true
        slowMotion = slow
        if !was { onVisibilityChange?(true, "card opened") }
        reconcile()
    }

    func hide(slow: Bool = false) {
        let was = wantsShown
        wantsShown = false
        slowMotion = slow
        removeMonitors()
        if was { onVisibilityChange?(false, "card closed") }
        reconcile()
    }

    /// Closes at once, with no animation: the card's live views (flow dots, gauge spark, clock)
    /// and event monitors stop right away. Used before sleep and when the screens go off.
    func closeNow(reason: String = "card closed for sleep") {
        guard wantsShown || onScreen || animating else { return }
        let was = wantsShown
        genie.cancel()
        wantsShown = false
        onScreen = false
        animating = false
        slowMotion = false
        openToSettings = false
        removeMonitors()
        panel.orderOut(nil)
        panel.contentView = nil
        container = nil
        model.showSettings = false
        if was { onVisibilityChange?(false, reason) }
    }

    private func occlusionChanged() {
        guard onScreen, !animating, !panel.occlusionState.contains(.visible) else { return }
        closeNow(reason: "card covered")
    }

    private func reconcile() {
        guard !animating, wantsShown != onScreen else { return }
        wantsShown ? present() : dismiss()
    }

    // MARK: Present / dismiss

    private func present() {
        onScreen = true
        animating = true
        model.showSettings = openToSettings
        model.revealed = false
        openToSettings = false
        monitor.refresh()

        let host = PanelHostingView(rootView: CardView(
            monitor: monitor, settings: settings, model: model,
            onSize: { [weak self] size in self?.contentSizeChanged(size) }))
        host.sizingOptions = []
        let container = CardContainerView(host: host)
        self.container = container

        let size = Self.measure(monitor: monitor, settings: settings, model: model)
        contentHeight = size.height
        let frame = placement(for: size)
        panel.setFrame(frame, display: false)
        container.frame = NSRect(origin: .zero, size: frame.size)
        container.autoresizingMask = [.width, .height]
        panel.contentView = container

        guard let image = Self.snapshot(monitor: monitor, settings: settings, model: model, frame: frame) else {
            revealPanel()
            finishAnimation()
            return
        }
        animate(image: image, frame: frame, opening: true,
                handoff: { [weak self] in self?.revealPanel() },
                completion: { [weak self] in self?.finishAnimation() })
    }

    private func dismiss() {
        onScreen = false
        animating = true
        let frame = panel.frame
        guard let image = Self.snapshot(monitor: monitor, settings: settings, model: model, frame: frame) else {
            panel.orderOut(nil)
            finishAnimation()
            return
        }
        animate(image: image, frame: frame, opening: false,
                handoff: { [weak self] in self?.panel.orderOut(nil) },
                completion: { [weak self] in self?.finishAnimation() })
    }

    private func revealPanel() {
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.invalidateShadow()
        // The gauge fills once the card has landed.
        withAnimation(.spring(duration: 0.9, bounce: 0.15)) { model.revealed = true }
    }

    private func animate(image: CGImage, frame: NSRect, opening: Bool,
                         handoff: @escaping () -> Void, completion: @escaping () -> Void) {
        let target = genieTarget(for: frame)
        switch settings.animationStyle {
        case .genie:
            genie.run(image: image, panelFrame: frame, bottomInset: CardView.insets.bottom, target: target, opening: opening,
                      duration: genieDuration(opening ? 0.38 : 0.34), level: panel.level,
                      handoff: handoff, completion: completion)
        case .spring:
            genie.runSpring(image: image, panelFrame: frame, target: target, opening: opening,
                            slowMotion: slowMotion ? 5 : 1, level: panel.level,
                            handoff: handoff, completion: completion)
        }
    }

    private func finishAnimation() {
        animating = false
        slowMotion = false
        if onScreen {
            if abs(panel.frame.height - contentHeight) > 0.5 { resizeToContent() }
            if wantsShown { installMonitors() }
        } else {
            panel.contentView = nil
            container = nil
            model.showSettings = false
        }
        reconcile()
    }

    private func genieDuration(_ normal: CFTimeInterval) -> CFTimeInterval {
        #if DEBUG
        if let slow = ProcessInfo.processInfo.environment["POWERSCOPE_GENIE_SECONDS"].flatMap(Double.init) { return slow }
        #endif
        return slowMotion ? normal * 5 : normal
    }

    // MARK: Rendering

    static func measure(monitor: PowerMonitor, settings: AppSettings, model: PanelModel) -> CGSize {
        let probe = NSHostingView(rootView: CardView(monitor: monitor, settings: settings, model: model, fillsWindow: false))
        let size = probe.fittingSize
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    /// The card as the genie sees it: opaque background and its own shadow, since vibrancy and the
    /// window shadow can't be captured. Rendered in an offscreen window on the panel's screen.
    static func snapshot(monitor: PowerMonitor, settings: AppSettings, model: PanelModel, frame: NSRect,
                         appearance: NSAppearance? = nil) -> CGImage? {
        let copy = PanelModel()
        copy.showSettings = model.showSettings
        copy.revealed = model.revealed
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = appearance
        let host = NSHostingView(rootView: CardView(monitor: monitor, settings: settings, model: copy, snapshot: true))
        host.frame = NSRect(origin: .zero, size: frame.size)
        window.contentView = host
        let image = Snapshot.capture(host)
        window.contentView = nil
        return image
    }

    // MARK: Layout

    private func placement(for size: CGSize) -> NSRect {
        let item = statusItemFrame()
        let screen = item.flatMap { r in NSScreen.screens.first { $0.frame.contains(NSPoint(x: r.midX, y: r.midY)) } }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let insets = CardView.insets
        let cardTop = min(item?.minY ?? visible.maxY, visible.maxY) - 6
        let anchorX = item?.midX ?? (visible.maxX - CardView.width / 2 - 12)
        let minX = visible.minX + 8 - insets.leading
        let maxX = visible.maxX - 8 - (size.width - insets.trailing)
        let x = min(max(anchorX - size.width / 2, minX), maxX)
        let top = cardTop + insets.top
        return NSRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
    }

    private func genieTarget(for frame: NSRect) -> NSPoint {
        if let item = statusItemFrame(), item.minY - frame.maxY < 60 {
            return NSPoint(x: item.midX, y: item.minY + 4)
        }
        return NSPoint(x: frame.midX, y: frame.maxY - CardView.insets.top)
    }

    private func contentSizeChanged(_ size: CGSize) {
        contentHeight = ceil(size.height)
        guard onScreen, !animating else { return }
        if contentHeight > panel.frame.height + 0.5 {
            resizeToContent()
        } else if contentHeight < panel.frame.height - 0.5 {
            // Let SwiftUI finish collapsing before the (transparent) window shrinks under it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.resizeToContent() }
        }
    }

    private func resizeToContent() {
        guard onScreen, !animating else { return }
        var frame = panel.frame
        let top = frame.maxY
        frame.size.height = contentHeight
        frame.origin.y = top - contentHeight
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    // MARK: Dismissal

    private func installMonitors() {
        if clickMonitor == nil {
            // The menu bar is drawn by another process on recent macOS, so a press on our own icon
            // arrives here as an "outside" click. Leave that one to the icon's toggle.
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let item = self.statusItemFrame(), item.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) { return }
                    self.outsideDismissAt = Date()
                    self.hide()
                }
            }
        }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }     // Escape
                MainActor.assumeIsolated { self?.hide() }
                return nil
            }
        }
    }

    private func removeMonitors() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        clickMonitor = nil
        keyMonitor = nil
    }
}

@MainActor
final class PanelModel: ObservableObject {
    @Published var showSettings = false
    /// False while the card is genie-ing out: the gauge starts empty and fills once it lands.
    @Published var revealed = true
}
