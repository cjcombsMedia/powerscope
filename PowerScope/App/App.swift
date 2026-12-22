import AppKit

@main
enum PowerScopeApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private lazy var monitor = PowerMonitor(settings: settings)
    private var statusItem: StatusItemController!
    private var panel: PanelController!
    private var power: PowerCoordinator!

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if DebugRender.runIfRequested(settings: settings) { return }
        #endif

        // No App Nap opt-out: the poll is slow while the card is closed, and the open card is a
        // visible window, which App Nap leaves alone. PowerCoordinator starts and stops all work.
        statusItem = StatusItemController(monitor: monitor, settings: settings)
        panel = PanelController(monitor: monitor, settings: settings) { [weak self] in self?.statusItem.frame() }
        power = PowerCoordinator(monitor: monitor, statusItem: statusItem, panel: panel)
        statusItem.onClick = { [weak self] slow in
            self?.power.userIsHere()
            self?.panel.toggle(slow: slow)
        }
        statusItem.onRightClick = { [weak self] in
            self?.power.userIsHere()
            self?.showMenu()
        }
        power.start()
        #if DEBUG
        power.simulateSleepIfRequested()
        #endif

        if CommandLine.arguments.contains("--open") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.panel.show() }
        }
    }

    /// Opened again while already running (Finder, Spotlight, `open -a`, or the Battery card on
    /// CJ's MacTools' notch shelf): show the card. An accessory app has no window for macOS to
    /// bring forward, so without this a second open does nothing visible.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard panel != nil, power != nil else { return false }   // debug renders return before these exist
        power.userIsHere()
        panel.show()
        return false
    }

    private func showMenu() {
        settings.refreshLoginStatus()
        let menu = NSMenu()
        menu.addItem(item(panel.isShown ? "Hide \(Brand.name)" : "Open \(Brand.name)", #selector(togglePanel)))
        menu.addItem(item("Settings…", #selector(openSettings)))
        menu.addItem(.separator())
        let login = item("Launch at Login", #selector(toggleLaunchAtLogin))
        login.state = settings.launchesAtLogin ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(Brand.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.popUp(menu)
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func togglePanel() { panel.toggle() }

    @objc private func openSettings() { panel.show(settingsPage: true) }

    @objc private func toggleLaunchAtLogin() {
        if let error = settings.setLaunchAtLogin(!settings.launchesAtLogin) {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error
            alert.runModal()
        }
    }
}
