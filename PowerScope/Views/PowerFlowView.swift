import SwiftUI

/// Adapter → Mac → Battery, with dots flowing along the links. Dot speed and line weight follow
/// the watts on each link, and the battery link runs backwards when the battery is supplying power.
/// Power the Mac sends out over USB-C gets its own row underneath.
///
/// On a desktop Mac (no battery) it reads Power supply → Mac → Devices: the third node is what
/// the Mac sends out over USB-C, and the Mac node is the whole draw minus that.
struct PowerFlowView: View {
    let reading: PowerSnapshot

    @State private var phases = FlowPhases()

    static let nodeSize: CGFloat = 40
    /// Links run through the node centers.
    private static let nodeY: CGFloat = nodeSize / 2
    private static let height: CGFloat = 76
    private static let nodeWidth: CGFloat = 90

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                TimelineView(.animation(minimumInterval: 1.0 / 45)) { timeline in
                    Canvas { ctx, size in
                        draw(in: &ctx, size: size, now: timeline.date)
                    }
                }
                GeometryReader { geo in
                    let xs = Self.nodeXs(width: geo.size.width)
                    if reading.isDesktop {
                        node(symbol: "powerplug.fill", tint: Palette.inflow, active: reading.incomingW != nil,
                             name: "Power supply", value: reading.incomingW.map { Format.watts($0) + " W" } ?? "n/a")
                            .position(x: xs.0, y: Self.height / 2)
                        node(symbol: "desktopcomputer", tint: Palette.system, active: true,
                             name: "Mac", value: desktopMacW.map { Format.watts($0) + " W" } ?? "n/a")
                            .position(x: xs.1, y: Self.height / 2)
                        node(symbol: "cable.connector", tint: Palette.accessory, active: !reading.accessoryOutputs.isEmpty,
                             name: "Devices", value: reading.accessoryOutputs.isEmpty ? "none" : Format.watts(reading.accessoryW) + " W")
                            .position(x: xs.2, y: Self.height / 2)
                    } else {
                        node(symbol: adapterSymbol, tint: Palette.inflow, active: connected,
                             name: "Adapter", value: adapterValue)
                            .position(x: xs.0, y: Self.height / 2)
                        node(symbol: "laptopcomputer", tint: Palette.system, active: true,
                             name: "Mac", value: reading.systemLoadW.map { Format.watts($0) + " W" } ?? "n/a")
                            .position(x: xs.1, y: Self.height / 2)
                        node(symbol: batterySymbol, tint: batteryTint, active: reading.hasBattery,
                             name: "Battery", value: batteryValue)
                            .position(x: xs.2, y: Self.height / 2)
                    }
                }
            }
            .frame(height: Self.height)

            ForEach(reading.accessoryOutputs) { output in
                AccessoryRow(output: output, phases: phases, desktop: reading.isDesktop)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: reading.accessoryOutputs.map(\.id))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    // MARK: Links

    private static func nodeXs(width: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let inset = nodeSize / 2 + 12
        return (inset, width / 2, width - inset)
    }

    private var connected: Bool { reading.externalConnected == true }

    /// The whole draw minus what goes out to devices.
    private var desktopMacW: Double? {
        reading.systemLoadW.map { max(0, $0 - reading.accessoryW) }
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, now: Date) {
        let xs = Self.nodeXs(width: size.width)
        let y = Self.nodeY
        let gap = Self.nodeSize / 2 + 5
        if reading.isDesktop {
            let inW = reading.incomingW
            let outW = reading.accessoryW
            phases.advance(to: now, adapter: FlowPhases.speed(inW ?? 0), battery: FlowPhases.speed(outW))
            Link(from: CGPoint(x: xs.0 + gap, y: y), to: CGPoint(x: xs.1 - gap, y: y),
                 watts: inW, color: Palette.inflow, reversed: false, phase: phases.adapter)
                .draw(in: &ctx, known: inW != nil)
            Link(from: CGPoint(x: xs.1 + gap, y: y), to: CGPoint(x: xs.2 - gap, y: y),
                 watts: outW, color: Palette.accessory, reversed: false, phase: phases.battery)
                .draw(in: &ctx, known: true)
            return
        }
        let inW = connected ? reading.incomingW : 0
        let batW = reading.batteryW ?? 0

        phases.advance(to: now, adapter: FlowPhases.speed(inW ?? 0), battery: FlowPhases.speed(abs(batW)))

        Link(from: CGPoint(x: xs.0 + gap, y: y), to: CGPoint(x: xs.1 - gap, y: y),
             watts: inW, color: Palette.inflow, reversed: false, phase: phases.adapter)
            .draw(in: &ctx, known: connected && inW != nil)
        let batteryFlowing = abs(batW) > PowerSnapshot.idleWatts && reading.hasBattery
        Link(from: CGPoint(x: xs.1 + gap, y: y), to: CGPoint(x: xs.2 - gap, y: y),
             watts: batteryFlowing ? abs(batW) : 0, color: batW < 0 ? Palette.discharge : Palette.charge,
             reversed: batW < 0, phase: phases.battery)
            .draw(in: &ctx, known: reading.batteryW != nil && reading.hasBattery)
    }

    // MARK: Nodes

    private func node(symbol: String, tint: Color, active: Bool, name: String, value: String) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [tint.opacity(active ? 0.32 : 0.08), tint.opacity(active ? 0.12 : 0.04)],
                                         center: .topLeading, startRadius: 0, endRadius: Self.nodeSize))
                Circle()
                    .strokeBorder(tint.opacity(active ? 0.55 : 0.18), lineWidth: 1)
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(active ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.tertiary))
            }
            .frame(width: Self.nodeSize, height: Self.nodeSize)
            VStack(spacing: 0) {
                Text(name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                RollingText(text: value, distance: 6)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .frame(width: Self.nodeWidth, height: Self.height, alignment: .top)
    }

    private var adapterSymbol: String {
        reading.port?.kind == .magSafe ? "powerplug.portrait.fill" : "powerplug.fill"
    }

    private var adapterValue: String {
        guard connected else { return "unplugged" }
        return reading.incomingW.map { Format.watts($0) + " W" } ?? "n/a"
    }

    private var batterySymbol: String {
        guard let p = reading.chargePercent else { return "battery.0percent" }
        if (reading.batteryW ?? 0) > PowerSnapshot.idleWatts { return "battery.100percent.bolt" }
        return switch p {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    private var batteryTint: Color {
        (reading.batteryW ?? 0) < -PowerSnapshot.idleWatts ? Palette.discharge : Palette.charge
    }

    private var batteryValue: String {
        guard reading.hasBattery else { return "none" }
        return reading.batteryW.map { Format.signedWatts($0) + " W" } ?? "n/a"
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if reading.isDesktop {
            if let w = reading.incomingW { parts.append("Power supply delivering \(Format.watts(w)) watts") }
            if !reading.accessoryOutputs.isEmpty { parts.append("devices drawing \(Format.watts(reading.accessoryW)) watts") }
            return parts.joined(separator: ", ")
        }
        if connected, let w = reading.incomingW { parts.append("Adapter supplying \(Format.watts(w)) watts") }
        if let w = reading.systemLoadW { parts.append("Mac using \(Format.watts(w)) watts") }
        if let w = reading.batteryW {
            parts.append(w > 0 ? "battery charging at \(Format.watts(w)) watts" : "battery supplying \(Format.watts(w)) watts")
        }
        return parts.joined(separator: ", ")
    }
}

/// Distance travelled by the dots on each link. Integrated per frame, so a change in speed
/// doesn't make the dots jump.
final class FlowPhases {
    private(set) var adapter: CGFloat = 0
    private(set) var battery: CGFloat = 0
    private(set) var accessory: CGFloat = 0
    private var last: Date?
    private var lastAccessory: Date?

    /// Points per second for a link carrying `watts`.
    static func speed(_ watts: Double) -> CGFloat {
        watts < 0.05 ? 0 : CGFloat(min(150, 16 + watts * 3.2))
    }

    static func thickness(_ watts: Double) -> CGFloat {
        CGFloat(min(6.5, 2 + watts * 0.1))
    }

    func advance(to now: Date, adapter a: CGFloat, battery b: CGFloat) {
        let dt = CGFloat(min(0.1, max(0, now.timeIntervalSince(last ?? now))))
        last = now
        adapter += a * dt
        battery += b * dt
    }

    func advanceAccessory(to now: Date, speed: CGFloat) {
        let dt = CGFloat(min(0.1, max(0, now.timeIntervalSince(lastAccessory ?? now))))
        lastAccessory = now
        accessory += speed * dt
    }
}

private struct Link {
    let from: CGPoint
    let to: CGPoint
    let watts: Double?
    let color: Color
    let reversed: Bool
    let phase: CGFloat

    static let spacing: CGFloat = 13

    func draw(in ctx: inout GraphicsContext, known: Bool) {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        let w = watts ?? 0
        let active = known && w > 0.05
        let thickness = FlowPhases.thickness(w)
        guard active else {
            ctx.stroke(path, with: .color(.primary.opacity(0.14)),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: known ? [] : [3, 4]))
            return
        }
        // Track, then the colored channel.
        ctx.stroke(path, with: .color(.primary.opacity(0.07)), style: StrokeStyle(lineWidth: thickness + 4, lineCap: .round))
        ctx.stroke(path, with: .linearGradient(Gradient(colors: [color.opacity(reversed ? 0.6 : 0.25), color.opacity(reversed ? 0.25 : 0.6)]),
                                               startPoint: from, endPoint: to),
                   style: StrokeStyle(lineWidth: thickness, lineCap: .round))

        let length = to.x - from.x
        let radius = thickness * 0.32 + 1.3
        let offset = phase.truncatingRemainder(dividingBy: Self.spacing)
        var d = offset
        ctx.drawLayer { dots in
            dots.addFilter(.shadow(color: color.opacity(0.9), radius: 3))
            while d < length {
                let x = reversed ? to.x - d : from.x + d
                // Fade dots in and out at the ends of the link.
                let edge = min(d, length - d)
                let alpha = min(1, edge / 10)
                dots.fill(Path(ellipseIn: CGRect(x: x - radius, y: from.y - radius, width: radius * 2, height: radius * 2)),
                          with: .color(.white.opacity(0.92 * alpha)))
                d += Self.spacing
            }
        }
    }
}

/// "Mac → USB-C device" for power the Mac is supplying to something plugged into it.
private struct AccessoryRow: View {
    let output: AccessoryOutput
    let phases: FlowPhases
    var desktop = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: desktop ? "desktopcomputer" : "laptopcomputer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.system.gradient)
            TimelineView(.animation(minimumInterval: 1.0 / 45)) { timeline in
                Canvas { ctx, size in
                    let speed = FlowPhases.speed(output.watts)
                    phases.advanceAccessory(to: timeline.date, speed: speed)
                    Link(from: CGPoint(x: 4, y: size.height / 2), to: CGPoint(x: size.width - 4, y: size.height / 2),
                         watts: output.watts, color: Palette.accessory, reversed: false, phase: phases.accessory)
                        .draw(in: &ctx, known: true)
                }
            }
            .frame(height: 16)
            Image(systemName: deviceSymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.accessory.gradient)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text("\(output.deviceName ?? "USB-C device") · ")
                    if isConnecting {
                        Text("Connecting…").foregroundStyle(.secondary)
                    } else {
                        RollingText(text: Format.watts(output.watts) + " W", distance: 6)
                    }
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.accessory.opacity(0.08)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Powering \(output.deviceName ?? "a USB-C device") at \(Format.watts(output.watts)) watts")
    }

    /// Just plugged in and not drawing yet: USB-PD is still negotiating.
    private var isConnecting: Bool {
        output.watts < 0.25 && Date().timeIntervalSince(output.connectedSince ?? .distantPast) < 6
    }

    /// "USB-C port 2 · 5.13 V × 1.65 A"
    private var detail: String {
        var parts: [String] = []
        if let n = output.portNumber {
            parts.append("USB-C port \(n)")
        } else if let i = output.portIndex {
            parts.append("port index \(i)")
        }
        if let v = output.voltage, let a = output.current {
            parts.append("\(Format.volts(v)) × \(Format.amps(a))")
        } else if parts.isEmpty {
            parts.append("powered by the Mac")
        }
        return parts.joined(separator: " · ")
    }

    private var deviceSymbol: String {
        let name = (output.deviceName ?? "").lowercased()
        if name.contains("iphone") { return "iphone.gen3" }
        if name.contains("ipad") { return "ipad.gen2" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("watch") { return "applewatch" }
        return "cable.connector"
    }
}
