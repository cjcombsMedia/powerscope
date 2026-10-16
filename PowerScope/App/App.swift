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
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if DebugRender.runIfRequested(settings: settings) { return }
        #endif

        // Keeps the poll cadence honest (no App Nap timer throttling) without blocking sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                         reason: "Sampling battery telemetry")
        statusItem = StatusItemController(monitor: monitor, settings: settings)
        panel = PanelController(monitor: monitor, settings: settings) { [weak self] in self?.statusItem.frame() }
        statusItem.onClick = { [weak self] slow in self?.panel.toggle(slow: slow) }
        statusItem.onRightClick = { [weak self] in self?.showMenu() }
        monitor.start()

        if CommandLine.arguments.contains("--open") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.panel.show() }
        }
    }

    private func showMenu() {
        settings.refreshLoginStatus()
        let menu = NSMenu()
        menu.addItem(item(panel.isShown ? "Hide PowerScope" : "Show PowerScope", #selector(togglePanel)))
        menu.addItem(item("Settings…", #selector(openSettings)))
        menu.addItem(.separator())
        let login = item("Launch at Login", #selector(toggleLaunchAtLogin))
        login.state = settings.launchesAtLogin ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit PowerScope", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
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
