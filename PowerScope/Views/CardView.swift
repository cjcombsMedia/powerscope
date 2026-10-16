import SwiftUI

enum Palette {
    static let inflow = Color(red: 0.16, green: 0.78, blue: 0.76)
    static let system = Color(red: 0.38, green: 0.55, blue: 1.0)
    static let charge = Color(nsColor: .systemGreen)
    static let discharge = Color(red: 1.0, green: 0.58, blue: 0.18)
    static let charger = Color(red: 1.0, green: 0.78, blue: 0.16)
    static let time = Color(red: 0.69, green: 0.49, blue: 1.0)
    static let accessory = Color(red: 0.62, green: 0.45, blue: 1.0)
}

extension Animation {
    /// Layout and text changes that sit next to numbers. A plain ease curve, not a spring.
    /// The numbers themselves roll with `RollingText`.
    static let numberChange = Animation.easeInOut(duration: 0.3)
}

struct CardView: View {
    static let width: CGFloat = 360
    static let cornerRadius: CGFloat = 20
    /// Transparent room around the card for its shadow; part of the window and the genie snapshot.
    static let insets = EdgeInsets(top: 10, leading: 22, bottom: 30, trailing: 22)

    @ObservedObject var monitor: PowerMonitor
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: PanelModel
    /// Drawn for the genie: an opaque background and its own shadow instead of live vibrancy.
    var snapshot = false
    var fillsWindow = true
    var onSize: (CGSize) -> Void = { _ in }

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let content = card
            .padding(Self.insets)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
        if fillsWindow {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            content
        }
    }

    private var r: PowerSnapshot { monitor.reading }

    private var level: ChargeLevel { settings.colors.level(for: r.chargePercent ?? 100) }

    private var card: some View {
        // The dashboard always sets the card's size, so flipping to settings doesn't resize the window.
        ZStack(alignment: .top) {
            dashboard
                .opacity(model.showSettings ? 0 : 1)
                .allowsHitTesting(!model.showSettings)
            if model.showSettings {
                SettingsView(settings: settings) {
                    withAnimation(.easeInOut(duration: 0.25)) { model.showSettings = false }
                }
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .padding(16)
        .frame(width: Self.width)
        .background { background }
    }

    private var dashboard: some View {
        VStack(spacing: 10) {
            header
            hero
            PowerFlowView(reading: r)
            tiles
            ConnectionBadge(reading: r)
            HealthStrip(reading: r)
            SparklineView(history: monitor.history, window: PowerMonitor.historyWindow)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.inflow, Palette.system], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text("PowerScope")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Text(sourceLine)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            LivePill(isLive: r.isLive, sample: monitor.sampleCount, telemetryDate: r.telemetryDate,
                     interval: settings.pollInterval)
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { model.showSettings = true }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
    }

    private var sourceLine: String {
        switch r.externalConnected {
        case true?: r.hasBattery ? "On power adapter" : "On power"
        case false?: "On battery"
        case nil: "Power source unknown"
        }
    }

    // MARK: Hero

    private var hero: some View {
        HStack(spacing: 16) {
            BatteryGauge(percent: r.hasBattery ? r.chargePercent : nil, color: level.color, state: r.state,
                         revealed: model.revealed)
                .frame(width: 118, height: 118)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.interpolate)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                StatePill(state: r.state)
                    .padding(.top, 2)
            }
            .animation(.numberChange, value: detail)
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        switch r.state {
        case .charging: "Charging"
        case .holding: "Not Charging"
        case .full: "Fully Charged"
        case .drainingOnAdapter: "Draining on Adapter"
        case .onBattery: "On Battery"
        case .noBattery: "No Battery"
        case .unknown: "Reading…"
        }
    }

    private var detail: String {
        switch r.state {
        case .charging:
            if let m = r.minutesToFull { return "Full in about \(Format.durationPhrase(minutes: m))." }
            return "Working out the time to full."
        case .holding:
            return r.chargeInhibited == true
                ? "Charging is on hold (Optimized Charging or a charge limit). The adapter runs the Mac."
                : "Plugged in. The adapter runs the Mac."
        case .full:
            return "The adapter runs the Mac."
        case .drainingOnAdapter:
            if let use = r.systemLoadW, let get = r.incomingW {
                return "The Mac uses \(Format.watts(use)) W but the adapter gives \(Format.watts(get)) W. The battery covers the rest."
            }
            return "The adapter can't keep up, so the battery covers the rest."
        case .onBattery:
            if let m = r.minutesToEmpty { return "About \(Format.durationPhrase(minutes: m)) left at this rate." }
            return "Working out the time remaining."
        case .noBattery:
            return "This Mac runs from its adapter."
        case .unknown:
            return "Waiting for the first reading."
        }
    }

    // MARK: Tiles

    private var tiles: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                MetricTile(title: "Incoming", symbol: "powerplug.fill", tint: Palette.inflow, value: incoming.0, caption: incoming.1)
                MetricTile(title: "System", symbol: "laptopcomputer", tint: Palette.system,
                           value: r.systemLoadW.map { .number(Format.watts($0), unit: "W") } ?? .unavailable,
                           caption: "Mac is using")
                MetricTile(title: "Battery", symbol: batterySymbol, tint: batteryTint, value: battery.0, caption: battery.1)
            }
            HStack(spacing: 8) {
                MetricTile(title: "Charger", symbol: "bolt.fill", tint: Palette.charger, value: charger.0, caption: charger.1)
                MetricTile(title: time.title, symbol: "hourglass", tint: Palette.time, value: time.value, caption: time.caption)
            }
        }
    }

    private var incoming: (TileValue, String?) {
        switch r.externalConnected {
        case false?: (.number("0.0", unit: "W"), "on battery")
        default: (r.incomingW.map { .number(Format.watts($0), unit: "W") } ?? .unavailable, "from adapter")
        }
    }

    private var battery: (TileValue, String?) {
        guard r.hasBattery else { return (.dash, "no battery") }
        guard let w = r.batteryW else { return (.unavailable, nil) }
        let caption = w > PowerSnapshot.idleWatts ? "charging" : w < -PowerSnapshot.idleWatts ? "discharging" : "idle"
        return (.number(Format.signedWatts(w), unit: "W"), caption)
    }

    private var batterySymbol: String {
        guard let w = r.batteryW, w > PowerSnapshot.idleWatts else { return "battery.50percent" }
        return "battery.100percent.bolt"
    }

    private var batteryTint: Color {
        guard let w = r.batteryW else { return Palette.charge }
        return w < -PowerSnapshot.idleWatts ? Palette.discharge : Palette.charge
    }

    private var charger: (TileValue, String?) {
        guard r.externalConnected != false else { return (.dash, "not plugged in") }
        guard let rated = r.adapter?.ratedW else { return (.unavailable, nil) }
        let v = r.port?.negotiatedVoltage ?? r.adapter?.voltage
        let a = r.port?.negotiatedCurrent ?? r.adapter?.current
        let caption = v.flatMap { v in a.map { "\(Format.volts(v)) · \(Format.amps($0))" } } ?? "rated"
        return (.number(Format.rating(rated), unit: "W"), caption)
    }

    private var time: (title: String, value: TileValue, caption: String?) {
        func minutes(_ m: Int?) -> TileValue {
            guard let m else { return .text("Calculating…") }
            let (value, unit) = Format.duration(minutes: m)
            return .number(value, unit: unit)
        }
        switch r.state {
        case .charging: return ("To Full", minutes(r.minutesToFull), "until 100%")
        case .onBattery: return ("Remaining", minutes(r.minutesToEmpty), "on battery")
        case .drainingOnAdapter: return ("Remaining", minutes(r.minutesToEmpty), "at this rate")
        case .holding, .full: return ("Time", .dash, "on adapter")
        case .noBattery: return ("Time", .dash, "no battery")
        case .unknown: return ("Time", .unavailable, nil)
        }
    }

    // MARK: Background

    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        let dark = scheme == .dark
        return ZStack {
            if snapshot {
                shape
                    .fill(dark ? Color(white: 0.16, opacity: 0.97) : Color(white: 0.955, opacity: 0.97))
                    .shadow(color: .black.opacity(dark ? 0.45 : 0.18), radius: 14, y: 7)
            }
            // A faint wash of the charge color from behind the gauge.
            shape.fill(RadialGradient(colors: [level.color.opacity(dark ? 0.16 : 0.08), .clear],
                                      center: UnitPoint(x: 0.2, y: 0.17), startRadius: 0, endRadius: 250))
            shape.strokeBorder(Color.primary.opacity(dark ? 0.14 : 0.08), lineWidth: 0.5)
        }
    }
}

private struct StatePill: View {
    let state: PowerState

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
            Text(label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
    }

    private var label: String {
        switch state {
        case .charging: "Power in"
        case .holding, .full: "On adapter"
        case .drainingOnAdapter: "Battery assisting"
        case .onBattery: "Power out"
        case .noBattery: "Adapter only"
        case .unknown: "Waiting"
        }
    }

    private var symbol: String {
        switch state {
        case .charging: "arrow.down.circle.fill"
        case .holding, .full, .noBattery: "powerplug.fill"
        case .drainingOnAdapter: "exclamationmark.triangle.fill"
        case .onBattery: "arrow.up.circle.fill"
        case .unknown: "ellipsis.circle.fill"
        }
    }

    private var tint: Color {
        switch state {
        case .charging: Palette.charge
        case .holding, .full, .noBattery: Palette.inflow
        case .drainingOnAdapter, .onBattery: Palette.discharge
        case .unknown: .secondary
        }
    }
}

/// "LIVE" with a ring that pulses each time a reading arrives. Without the SMC's live sensors it
/// says how old the battery's last registry refresh is instead, so a frozen number never looks live.
private struct LivePill: View {
    let isLive: Bool
    let sample: Int
    let telemetryDate: Date?
    let interval: Double

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                if isLive {
                    Circle()
                        .stroke(Palette.charge, lineWidth: 1.5)
                        .phaseAnimator(Pulse.allCases, trigger: sample) { ring, phase in
                            ring.scaleEffect(phase.scale).opacity(phase.opacity)
                        } animation: { phase in
                            phase == .expand ? .easeOut(duration: 0.9) : nil
                        }
                }
                Circle()
                    .fill(isLive ? Palette.charge : Color.secondary)
                    .frame(width: 6, height: 6)
            }
            .frame(width: 12, height: 12)
            if isLive {
                Text("LIVE")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Palette.charge)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(staleText(at: context.date))
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.leading, 5)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill((isLive ? Palette.charge : Color.secondary).opacity(0.13)))
        .help(isLive
              ? "Watts update every \(Int(interval)) s from the power sensors. Battery details refresh about once a minute."
              : "This Mac's live power sensors aren't available. Readings refresh when macOS updates the battery, about once a minute.")
    }

    private func staleText(at now: Date) -> String {
        guard let telemetryDate else { return "Not live" }
        let age = max(0, Int(now.timeIntervalSince(telemetryDate)))
        return age < 60 ? "Updated \(age) s ago" : "Updated \(age / 60) min ago"
    }

    private enum Pulse: CaseIterable {
        case rest, start, expand

        var scale: CGFloat { self == .start ? 0.5 : 1.7 }
        var opacity: Double { self == .start ? 0.9 : 0 }
    }
}
