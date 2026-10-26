import SwiftUI

@main
struct PowerScopePhoneApp: App {
    @StateObject private var monitor = PhoneMonitor()
    @State private var started = false

    var body: some Scene {
        WindowGroup {
            PhoneView(monitor: monitor)
                .onAppear {
                    guard !started else { return }
                    started = true
                    monitor.start()
                }
        }
    }
}

/// The iPhone's own power, in the Mac card's style. iOS doesn't share live watts, temperature,
/// health or cycles with apps, so those say so instead of showing a made-up number.
struct PhoneView: View {
    @ObservedObject var monitor: PhoneMonitor
    @Environment(\.colorScheme) private var scheme

    private var r: PhoneReading { monitor.reading }
    private var level: ChargeLevel { ChargeColors.standard.level(for: r.percent ?? 100) }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                VStack(spacing: 14) {
                    hero
                    PhoneFlowView(reading: r)
                }
                .padding(14)
                .tileBackground(radius: 20)
                tiles
                HistoryCard(history: monitor.history, color: level.color)
                privateSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(background.ignoresSafeArea())
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.inflow, Palette.system], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "bolt.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text("PowerScope")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                Text("\(PhonePowerReader.modelName) · \(r.externalConnected == true ? "On power" : "On battery")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            PhoneLivePill(sample: monitor.sampleCount)
        }
        .padding(.top, 4)
    }

    // MARK: Hero

    private var hero: some View {
        HStack(spacing: 18) {
            BatteryGauge(percent: r.percent, color: level.color, state: r.state, revealed: true)
                .frame(width: 140, height: 140)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        switch r.state {
        case .charging: r.finishingCharge == true ? "Topping Off" : "Charging"
        case .holding: "Not Charging"
        case .full: "Fully Charged"
        case .onBattery: "On Battery"
        case .drainingOnAdapter: "Charging"
        case .noBattery, .unknown: "Reading…"
        }
    }

    private var detail: String {
        switch r.state {
        case .charging, .drainingOnAdapter:
            if let m = r.minutesToFull { return "Full in about \(Format.durationPhrase(minutes: m))." }
            return r.finishingCharge == true ? "Charging the last few percent slowly." : "iOS is working out the time to full."
        case .holding:
            return "Plugged in. iOS is holding the charge (Optimized Charging or a charge limit)."
        case .full:
            return "Running on the charger."
        case .onBattery:
            if let m = r.minutesToEmpty { return "About \(Format.durationPhrase(minutes: m)) left." }
            return "iOS hasn't estimated the time remaining."
        case .noBattery, .unknown:
            return "Waiting for the first reading."
        }
    }

    // MARK: Tiles

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            MetricTile(title: "Charger", symbol: "bolt.fill", tint: Palette.charger, value: chargerValue, caption: chargerCaption)
            MetricTile(title: "Connection", symbol: connectionSymbol, tint: Palette.inflow, value: connectionValue,
                       caption: connectionCaption)
            MetricTile(title: time.title, symbol: "hourglass", tint: Palette.time, value: time.value, caption: time.caption)
            MetricTile(title: "Charge Rate", symbol: "chart.line.uptrend.xyaxis", tint: Palette.system, value: rateValue,
                       caption: monitor.ratePerHour == nil ? "measuring while open" : "measured this session")
            MetricTile(title: "Low Power", symbol: "battery.25percent", tint: Palette.charger,
                       value: .number(r.lowPowerMode ? "On" : "Off", unit: nil),
                       caption: r.lowPowerMode ? "saving battery" : "Low Power Mode")
            MetricTile(title: "Heat", symbol: "thermometer.medium", tint: heatTint, value: .number(heatText, unit: nil),
                       caption: "iOS thermal state")
        }
    }

    private var chargerValue: TileValue {
        guard r.externalConnected == true else { return .dash }
        guard let w = r.charger?.watts else { return .unavailable }
        return .number(Format.rating(w), unit: "W")
    }

    private var chargerCaption: String? {
        guard r.externalConnected == true else { return "not plugged in" }
        guard let v = r.charger?.volts, let a = r.charger?.amps else { return "rated" }
        return "\(Format.volts(v)) · \(Format.amps(a))"
    }

    private var connectionValue: TileValue {
        guard r.externalConnected == true else { return .dash }
        guard let wireless = r.charger?.wireless else { return .number("Wired", unit: nil) }
        return .number(wireless ? "Wireless" : "Wired", unit: nil)
    }

    private var connectionSymbol: String { r.charger?.wireless == true ? "wave.3.right" : "cable.connector" }

    private var connectionCaption: String? {
        guard r.externalConnected == true, let c = r.charger else { return r.externalConnected == true ? nil : "on battery" }
        if let name = c.name { return name }
        let pd = c.kind?.lowercased().contains("pd") == true
        let volts: [Double] = Array(Set(c.options.map(\.volts))).sorted()
        let voltages: [String] = volts.map { Format.volts($0) }
        if pd, !voltages.isEmpty { return "USB-PD · " + voltages.joined(separator: ", ") }
        return pd ? "USB-PD charger" : c.kind
    }

    private var time: (title: String, value: TileValue, caption: String?) {
        func minutes(_ m: Int?, missing: String) -> TileValue {
            guard let m else { return .text(missing) }
            let (value, unit) = Format.duration(minutes: m)
            return .number(value, unit: unit)
        }
        switch r.state {
        case .charging, .drainingOnAdapter: return ("To Full", minutes(r.minutesToFull, missing: "Calculating…"), "until 100%")
        case .onBattery: return ("Remaining", minutes(r.minutesToEmpty, missing: "No estimate"), "on battery")
        case .holding, .full: return ("Time", .dash, "on charger")
        case .noBattery, .unknown: return ("Time", .unavailable, nil)
        }
    }

    private var rateValue: TileValue {
        guard let rate = monitor.ratePerHour else { return .text("Collecting…") }
        return .number((rate > 0 ? "+" : Format.minus) + String(format: "%.0f", abs(rate)), unit: "%/hr")
    }

    private var heatText: String {
        switch r.thermal {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Hot"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }

    private var heatTint: Color {
        switch r.thermal {
        case .nominal: Palette.inflow
        case .fair: Palette.charger
        default: Palette.discharge
        }
    }

    // MARK: What iOS keeps private

    private var privateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("IOS KEEPS THESE PRIVATE")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                MetricTile(title: "Live Watts", symbol: "bolt.horizontal.fill", tint: Palette.inflow, value: .unavailable)
                MetricTile(title: "Battery Health", symbol: "heart.fill", tint: Color(red: 1, green: 0.35, blue: 0.5), value: .unavailable)
                MetricTile(title: "Temperature", symbol: "thermometer.medium", tint: Palette.discharge, value: .unavailable)
                MetricTile(title: "Cycle Count", symbol: "arrow.triangle.2.circlepath", tint: Palette.system, value: .unavailable)
            }
            Text("iOS doesn't let apps read the battery's sensors. Battery health and cycle count are in Settings › Battery. On the Mac, PowerScope shows all of these.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private var background: some View {
        let dark = scheme == .dark
        return ZStack {
            Color(uiColor: .systemBackground)
            RadialGradient(colors: [level.color.opacity(dark ? 0.16 : 0.10), .clear],
                           center: UnitPoint(x: 0.25, y: 0.12), startRadius: 0, endRadius: 420)
        }
    }
}

/// Charger → iPhone, with dots flowing while it charges.
private struct PhoneFlowView: View {
    let reading: PhoneReading
    @State private var phase = FlowClock()

    var body: some View {
        HStack(spacing: 0) {
            node(symbol: reading.charger?.wireless == true ? "wave.3.right" : "powerplug.fill", tint: Palette.inflow,
                 active: connected, name: "Charger",
                 value: connected ? (reading.charger?.watts.map { Format.rating($0) + " W" } ?? "plugged in") : "unplugged")
            TimelineView(.animation(minimumInterval: 1.0 / 45)) { timeline in
                Canvas { ctx, size in draw(&ctx, size: size, now: timeline.date) }
            }
            .frame(height: 42)
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity, alignment: .top)
            node(symbol: "iphone.gen3", tint: Palette.charge, active: true, name: PhonePowerReader.modelName,
                 value: reading.percent.map { "\(Int($0.rounded()))%" } ?? "—")
        }
        .frame(height: 78)
    }

    private var connected: Bool { reading.externalConnected == true }
    private var flowing: Bool { connected && reading.isCharging == true }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, now: Date) {
        var path = Path()
        let y = size.height / 2
        path.move(to: CGPoint(x: 0, y: y))
        path.addLine(to: CGPoint(x: size.width, y: y))
        guard flowing else {
            ctx.stroke(path, with: .color(.primary.opacity(0.14)),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: connected ? [] : [3, 4]))
            return
        }
        // No live watts on iPhone: the speed follows the charger's rating instead.
        let watts = reading.charger?.watts ?? 10
        let thickness = CGFloat(min(6, 2 + watts * 0.12))
        ctx.stroke(path, with: .color(.primary.opacity(0.07)), style: StrokeStyle(lineWidth: thickness + 4, lineCap: .round))
        ctx.stroke(path, with: .linearGradient(Gradient(colors: [Palette.inflow.opacity(0.25), Palette.charge.opacity(0.6)]),
                                               startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)),
                   style: StrokeStyle(lineWidth: thickness, lineCap: .round))
        let offset = phase.advance(to: now, speed: CGFloat(min(120, 16 + watts * 3.2)))
        let spacing: CGFloat = 13
        let radius = thickness * 0.32 + 1.3
        ctx.drawLayer { dots in
            dots.addFilter(.shadow(color: Palette.charge.opacity(0.9), radius: 3))
            var d = offset.truncatingRemainder(dividingBy: spacing)
            while d < size.width {
                let alpha = min(1, min(d, size.width - d) / 10)
                dots.fill(Path(ellipseIn: CGRect(x: d - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                          with: .color(.white.opacity(0.92 * alpha)))
                d += spacing
            }
        }
    }

    private func node(symbol: String, tint: Color, active: Bool, name: String, value: String) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [tint.opacity(active ? 0.32 : 0.08), tint.opacity(active ? 0.12 : 0.04)],
                                         center: .topLeading, startRadius: 0, endRadius: 42))
                Circle().strokeBorder(tint.opacity(active ? 0.55 : 0.18), lineWidth: 1)
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(active ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.tertiary))
            }
            .frame(width: 42, height: 42)
            Text(name)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            RollingText(text: value, distance: 6)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 96)
    }
}

/// Distance the dots have travelled, integrated per frame so speed changes don't make them jump.
private final class FlowClock {
    private var travelled: CGFloat = 0
    private var last: Date?

    func advance(to now: Date, speed: CGFloat) -> CGFloat {
        let dt = CGFloat(min(0.1, max(0, now.timeIntervalSince(last ?? now))))
        last = now
        travelled += speed * dt
        return travelled
    }
}

/// Charge over this session (the app only records while it's open).
private struct HistoryCard: View {
    let history: [ChargeSample]
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("THIS SESSION")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer()
                if let first = history.first, let last = history.last, last.date.timeIntervalSince(first.date) > 60 {
                    Text("\(Int(first.percent.rounded()))% → \(Int(last.percent.rounded()))% in \(Format.durationPhrase(minutes: max(1, Int(last.date.timeIntervalSince(first.date) / 60))))")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }
            ZStack {
                Canvas { ctx, size in draw(&ctx, size: size) }
                if history.count < 2 {
                    Text("Charge is recorded while PowerScope is open")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(height: 64)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .tileBackground()
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize) {
        for f in [0.0, 0.5, 1.0] {
            var line = Path()
            let y = 2 + (size.height - 4) * f
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))
            ctx.stroke(line, with: .color(.primary.opacity(f == 1 ? 0.12 : 0.06)), style: StrokeStyle(lineWidth: 0.5, dash: f == 1 ? [] : [2, 3]))
        }
        guard history.count >= 2, let start = history.first?.date, let end = history.last?.date else { return }
        let span = max(600, end.timeIntervalSince(start))      // at least 10 minutes wide
        let x0 = start
        let points = history.map { s in
            CGPoint(x: 4 + (size.width - 8) * CGFloat(s.date.timeIntervalSince(x0) / span),
                    y: 2 + (size.height - 4) * CGFloat(1 - s.percent / 100))
        }
        var line = Path()
        line.move(to: points[0])
        for p in points.dropFirst() { line.addLine(to: p) }
        var area = line
        area.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
        area.addLine(to: CGPoint(x: points[0].x, y: size.height))
        area.closeSubpath()
        ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.28), color.opacity(0)]),
                                             startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        if let last = points.last {
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(color))
        }
    }
}

/// "LIVE", pulsing with each reading, like the Mac app's header.
private struct PhoneLivePill: View {
    let sample: Int

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle()
                    .stroke(Palette.charge, lineWidth: 1.5)
                    .phaseAnimator(Pulse.allCases, trigger: sample) { ring, phase in
                        ring.scaleEffect(phase.scale).opacity(phase.opacity)
                    } animation: { phase in
                        phase == .expand ? .easeOut(duration: 0.9) : nil
                    }
                Circle().fill(Palette.charge).frame(width: 6, height: 6)
            }
            .frame(width: 12, height: 12)
            Text("LIVE")
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Palette.charge)
        }
        .padding(.leading, 6)
        .padding(.trailing, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(Palette.charge.opacity(0.13)))
    }

    private enum Pulse: CaseIterable {
        case rest, start, expand
        var scale: CGFloat { self == .start ? 0.5 : 1.7 }
        var opacity: Double { self == .start ? 0.9 : 0 }
    }
}
