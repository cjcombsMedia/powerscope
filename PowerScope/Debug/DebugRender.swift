#if DEBUG
import AppKit
import SwiftUI

/// `PowerScope --debug-render <dir>`: writes card snapshots for a set of power states, the menu bar
/// glyphs, and genie / spring frames as PNGs, then quits.
enum DebugRender {
    @MainActor static func runIfRequested(settings: AppSettings) -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--debug-render"), i + 1 < args.count else { return false }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let monitor = PowerMonitor(settings: settings)
        // Two energy samples, so the new section renders with real apps instead of "Measuring…".
        // A desktop's GPU and CPU readings also need two samples, taken across the same wait.
        let desktopSampler = DesktopSampler()
        _ = desktopSampler.sample()
        monitor.energy.start()
        RunLoop.current.run(until: Date().addingTimeInterval(2.8))
        var check = LiveBatteryCheck()
        var live = check.combine(PowerReader.read())
        if !live.hasBattery { live.desktop = desktopSampler.sample() }
        desktopSampler.stop()
        let scenarios: [(String, PowerSnapshot, NSAppearance.Name, Bool)] = [
            ("live-dark", live, .darkAqua, false),
            ("live-light", live, .aqua, false),
            ("magsafe-charging-dark", magSafeCharging, .darkAqua, false),
            ("usbc-draining-light", usbCDraining, .aqua, false),
            ("battery-dark", onBattery, .darkAqua, false),
            ("holding-light", holding, .aqua, false),
            ("limit-80-dark", limited(80, at: 80), .darkAqua, false),
            ("limit-80-light", limited(80, at: 80), .aqua, false),
            ("limit-95-optimized-dark", limited(95, hold: 80, at: 80), .darkAqua, false),
            ("limit-80-draining-dark", limited(80, at: 92, batteryW: -14.2), .darkAqua, false),
            ("limit-80-past-dark", limited(80, at: 100), .darkAqua, false),
            ("limit-80-charging-light", limited(80, at: 61, batteryW: 38), .aqua, false),
            ("intel-dark", intel, .darkAqua, false),
            ("desktop-busy-dark", desktopBusy, .darkAqua, false),
            ("desktop-busy-light", desktopBusy, .aqua, false),
            ("desktop-settings-dark", desktopBusy, .darkAqua, true),
            ("settings-dark", magSafeCharging, .darkAqua, true),
            ("settings-light", usbCDraining, .aqua, true),
        ]

        var genieSource: (CGImage, NSRect)?
        for (name, snapshot, appearance, settingsPage) in scenarios {
            monitor.debugApply(snapshot, history: history(for: snapshot))
            let model = PanelModel()
            model.showSettings = settingsPage
            let size = PanelController.measure(monitor: monitor, settings: settings, model: model)
            let frame = NSRect(x: 400, y: 300, width: size.width, height: size.height)
            guard let image = PanelController.snapshot(monitor: monitor, settings: settings, model: model, frame: frame,
                                                       appearance: NSAppearance(named: appearance)) else {
                print("snapshot failed: \(name)")
                continue
            }
            write(image, to: dir.appendingPathComponent("card-\(name).png"))
            print("card-\(name): \(Int(size.width))x\(Int(size.height)) pt, \(image.width)x\(image.height) px")
            if name == "magsafe-charging-dark" { genieSource = (image, frame) }
        }

        renderGlyphs(settings: settings, to: dir.appendingPathComponent("menubar-glyphs.png"))

        if let (image, panelFrame) = genieSource {
            // Pretend the status item sits above the card, a little right of center, as in the menu bar.
            let target = NSPoint(x: panelFrame.midX + 60, y: panelFrame.maxY - CardView.insets.top + 10)
            let pad = GenieAnimator.targetWidth
            let frame = panelFrame.union(NSRect(x: target.x - pad, y: target.y - 2, width: pad * 2, height: 4))
                .insetBy(dx: -2, dy: -2).integral
            let geometry = GenieAnimator.geometry(panelFrame: panelFrame, overlay: frame, bottomInset: CardView.insets.bottom,
                                                  target: target)
            for p in [0.0, 0.25, 0.45, 0.65, 0.8, 0.92] as [CGFloat] {
                // Same layer construction as the live animation, rendered offscreen.
                let (root, container) = canvas(size: frame.size)
                let strips = GenieAnimator.makeStrips(image: image, geometry: geometry, scale: 2, in: container)
                for s in strips { GenieAnimator.place(s, geometry.layerFrame(top: s.top, bottom: s.bottom, progress: p)) }
                container.opacity = Float(geometry.opacity(p))
                render(root, size: frame.size, to: dir.appendingPathComponent(String(format: "genie-%.2f.png", p)))
            }
            for scale in [0.1, 0.4, 0.75, 1.0] as [CGFloat] {
                let (root, container) = canvas(size: frame.size)
                let card = CALayer()
                card.contents = image
                card.contentsGravity = .resize
                let local = CGRect(x: panelFrame.minX - frame.minX, y: panelFrame.minY - frame.minY,
                                   width: panelFrame.width, height: panelFrame.height)
                let anchor = CGPoint(x: target.x - frame.minX, y: target.y - frame.minY)
                card.bounds = CGRect(origin: .zero, size: local.size)
                card.anchorPoint = CGPoint(x: (anchor.x - local.minX) / local.width, y: (anchor.y - local.minY) / local.height)
                card.position = anchor
                card.transform = CATransform3DMakeScale(scale, scale, 1)
                card.opacity = Float(min(1, scale * 2))
                container.addSublayer(card)
                render(root, size: frame.size, to: dir.appendingPathComponent(String(format: "spring-%.2f.png", scale)))
            }
        }
        NSApp.terminate(nil)
        return true
    }

    // MARK: Scenarios

    private static var magSafeCharging: PowerSnapshot {
        var s = base(percent: 64)
        s.externalConnected = true
        s.isCharging = true
        s.incomingW = 61.8
        s.systemLoadW = 16.4
        s.batteryW = 45.4
        s.minutesToFull = 52
        s.adapter = AdapterInfo(name: "70W USB-C Power Adapter", ratedW: 70, voltage: 20, current: 3.5, isWireless: false)
        s.port = PowerPort(kind: .magSafe, typeName: "MagSafe 3", number: 1, sourceName: "USB-PD",
                           negotiatedVoltage: 20, negotiatedCurrent: 3.5, negotiatedW: 70, isOnlyPortOfKind: true)
        s.temperatureC = 33.4
        return s
    }

    private static var usbCDraining: PowerSnapshot {
        var s = base(percent: 19)
        s.externalConnected = true
        s.isCharging = true
        s.incomingW = 7.1
        s.systemLoadW = 22.3
        s.batteryW = -15.2
        s.minutesToEmpty = 44
        s.adapter = AdapterInfo(name: nil, ratedW: 8, voltage: 5, current: 1.5, isWireless: false)
        s.port = PowerPort(kind: .usbC, typeName: "USB-C", number: 1, sourceName: "Brick ID",
                           negotiatedVoltage: 5, negotiatedCurrent: 1.5, negotiatedW: 7.5)
        s.accessoryOutputs = [AccessoryOutput(portIndex: 2, watts: 8.4, voltage: 5.13, current: 1.65, portNumber: 2, deviceName: "iPhone")]
        return s
    }

    private static var onBattery: PowerSnapshot {
        var s = base(percent: 42)
        s.externalConnected = false
        s.isCharging = false
        s.incomingW = 0
        s.systemLoadW = 9.4
        s.batteryW = -9.4
        s.minutesToEmpty = 251
        return s
    }

    private static var holding: PowerSnapshot {
        var s = base(percent: 80)
        s.externalConnected = true
        s.isCharging = false
        s.chargeInhibited = true
        s.incomingW = 12.6
        s.systemLoadW = 12.4
        s.batteryW = 0.1
        s.adapter = AdapterInfo(name: "96W USB-C Power Adapter", ratedW: 96, voltage: 20, current: 4.7, isWireless: false)
        s.port = PowerPort(kind: .magSafe, typeName: "MagSafe 3", number: 1, sourceName: "USB-PD",
                           negotiatedVoltage: 20, negotiatedCurrent: 4.7, negotiatedW: 94, isOnlyPortOfKind: true)
        return s
    }

    /// Plugged in with a charge limit. macOS says "charged" once it gets there.
    private static func limited(_ manual: Int, hold: Int? = nil, at percent: Double, batteryW: Double = 0.1) -> PowerSnapshot {
        var s = holding
        s.chargePercent = percent
        s.limits = ChargeLimits(manual: manual, optimizedHold: hold)
        s.fullyCharged = batteryW < 1 && hold == nil
        s.batteryW = batteryW
        s.isCharging = batteryW > 1
        s.incomingW = max(0, 12.4 + batteryW)
        s.minutesToFull = batteryW > 1 ? 48 : nil
        return s
    }

    /// What an Intel MacBook reports: no telemetry, no port entries, older keys.
    private static var intel: PowerSnapshot {
        var s = PowerSnapshot()
        s.date = Date()
        s.hasBattery = true
        s.chargePercent = 12
        s.externalConnected = true
        s.isCharging = true
        s.batteryW = 31.2
        s.adapter = AdapterInfo(name: nil, ratedW: 87, voltage: 20.3, current: 4.3, isWireless: false)
        s.cycleCount = 612
        s.designCapacity = 7336
        s.fullChargeCapacity = 6022
        s.temperatureC = 31.0
        s.telemetryDate = Date().addingTimeInterval(-42)   // no live sensors: the pill shows the data's age
        return s
    }

    /// A Mac mini under load, warm, powering a phone over USB-C.
    private static var desktopBusy: PowerSnapshot {
        var s = PowerSnapshot()
        s.date = Date()
        s.externalConnected = true
        s.incomingW = 48.6
        s.systemLoadW = 48.6
        s.isLive = true
        s.accessoryOutputs = [AccessoryOutput(portIndex: 1, watts: 7.9, voltage: 5.12, current: 1.54, portNumber: 1, deviceName: "iPhone")]
        s.desktop = DesktopReading(modelName: "Mac mini (M6)", gpuW: 11.2, gpuSupported: true, cpuLoad: 63, cpuCores: 12,
                                   fan: FanReading(rpm: 2_430, minRPM: 1_000, maxRPM: 4_900), chipTemperatureC: 78.4,
                                   chipSensorCount: 31, ssdTemperatureC: 47, thermal: .fair)
        return s
    }

    private static func base(percent: Double) -> PowerSnapshot {
        var s = PowerSnapshot()
        s.date = Date()
        s.hasBattery = true
        s.chargePercent = percent
        s.fullyCharged = false
        s.chargeInhibited = false
        s.cycleCount = 94
        s.designCycleCount = 1000
        s.fullChargeCapacity = 5677
        s.designCapacity = 5760
        s.temperatureC = 29.2
        s.batteryVoltage = 11.0
        s.isLive = true
        return s
    }

    private static func history(for s: PowerSnapshot) -> [PowerSample] {
        let now = Date()
        return (0..<150).map { k in
            let t = Double(k)
            let wobble = sin(t / 9) * 0.18 + sin(t / 3.1) * 0.07
            return PowerSample(date: now.addingTimeInterval(-298 + t * 2),
                               incomingW: s.incomingW.map { max(0, $0 * (1 + wobble * 0.4)) },
                               systemLoadW: s.systemLoadW.map { max(0, $0 * (1 + wobble + (k > 110 && k < 125 ? 0.6 : 0))) },
                               gpuW: s.desktop?.gpuW.map { max(0, $0 * (1 + wobble * 1.5)) })
        }
    }

    // MARK: Glyphs

    @MainActor private static func renderGlyphs(settings: AppSettings, to url: URL) {
        let states: [(Double, BatteryGlyph.Overlay)] = [(100, .plug), (82, .bolt), (64, .none), (50, .none), (35, .bolt), (19, .plug), (8, .none)]
        let scale: CGFloat = 4
        let cell = NSSize(width: 72, height: 24)
        let size = NSSize(width: cell.width * CGFloat(states.count), height: cell.height * 2)
        let limitedColumns: Set = [1, 5]      // shown with the charge limit shield
        let image = NSImage(size: NSSize(width: size.width * scale, height: size.height * scale), flipped: false) { _ in
            for (row, name) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
                let appearance = NSAppearance(named: name)!
                let y = CGFloat(1 - row) * cell.height * scale
                (row == 0 ? NSColor(white: 0.93, alpha: 1) : NSColor(white: 0.16, alpha: 1)).setFill()
                NSRect(x: 0, y: y, width: size.width * scale, height: cell.height * scale).fill()
                for (col, state) in states.enumerated() {
                    // With the percentage, as the menu bar shows it by default.
                    let glyph = BatteryGlyph.image(percent: state.0, fill: settings.colors.level(for: state.0).nsColor,
                                                   overlay: state.1, label: "\(Int(state.0))%", limited: limitedColumns.contains(col),
                                                   appearance: appearance)
                    let g = glyph.size
                    let origin = NSPoint(x: (CGFloat(col) * cell.width + (cell.width - g.width) / 2) * scale,
                                         y: y + (cell.height - g.height) / 2 * scale)
                    glyph.draw(in: NSRect(origin: origin, size: NSSize(width: g.width * scale, height: g.height * scale)))
                }
            }
            return true
        }
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { write(cg, to: url) }
    }

    // MARK: Output

    private static func canvas(size: CGSize) -> (CALayer, CALayer) {
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        root.backgroundColor = NSColor(white: 0.35, alpha: 1).cgColor
        let container = CALayer()
        container.frame = root.bounds
        root.addSublayer(container)
        return (root, container)
    }

    private static func render(_ root: CALayer, size: CGSize, to url: URL) {
        let w = Int(size.width * 2), h = Int(size.height * 2)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: 2, y: 2)
        root.render(in: ctx)
        if let out = ctx.makeImage() { write(out, to: url) }
    }

    private static func write(_ image: CGImage, to url: URL) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
