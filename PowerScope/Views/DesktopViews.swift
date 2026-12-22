import SwiftUI

// The parts of the card a desktop Mac (no battery) shows instead of the battery's.

extension PowerBreakdown.Kind {
    var title: String {
        switch self {
        case .apps: "Apps"
        case .gpu: "GPU"
        case .devices: "Devices"
        case .rest: "Rest of Mac"
        }
    }

    var color: Color {
        switch self {
        case .apps: Palette.system
        case .gpu: Palette.charger
        case .devices: Palette.accessory
        case .rest: Palette.inflow
        }
    }

    var help: String {
        switch self {
        case .apps: "What the kernel billed to the apps PowerScope can read, mostly their CPU time."
        case .gpu: "The GPU's own energy counter."
        case .devices: "Power the Mac is sending out over USB-C."
        case .rest: "Everything else: system processes, memory, storage, the fan, the ports and the power supply's losses inside the Mac."
        }
    }
}

// MARK: - Hero

/// The hero and its legend. Watches the energy meter, whose app total is one slice of the dial.
struct DesktopSummary: View {
    @ObservedObject var meter: EnergyMeter
    let reading: PowerSnapshot
    let history: [PowerSample]
    let pricePerKWh: Double
    let revealed: Bool

    var body: some View {
        let breakdown = PowerBreakdown(total: reading.systemLoadW, apps: meter.totalWatts, gpu: reading.desktop?.gpuW,
                                       devices: reading.accessoryW)
        let cost = EnergyCost.averageWatts(history).map { EnergyCost(averageW: $0, pricePerKWh: pricePerKWh) }
        VStack(spacing: 10) {
            DesktopHero(reading: reading, breakdown: breakdown, cost: cost, revealed: revealed)
            BreakdownLegend(breakdown: breakdown)
        }
    }
}

/// The dial (where the watts go, with the total in the middle), the model, the cost projection
/// and the thermal state.
struct DesktopHero: View {
    let reading: PowerSnapshot
    let breakdown: PowerBreakdown?
    let cost: EnergyCost?
    let revealed: Bool

    var body: some View {
        HStack(spacing: 16) {
            PowerDial(total: reading.systemLoadW, breakdown: breakdown, revealed: revealed)
                .frame(width: 118, height: 118)
            VStack(alignment: .leading, spacing: 5) {
                Text(reading.desktop?.modelName ?? "This Mac")
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(costText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                ThermalPill(level: reading.desktop?.thermal ?? .nominal)
                    .padding(.top, 2)
            }
            .animation(.numberChange, value: costText)
            Spacer(minLength: 0)
        }
    }

    /// "Around the clock at this rate: 0.55 kWh a day, $3.01 a month." A what-if, worded as one.
    private var costText: String {
        guard let cost else {
            return reading.systemLoadW == nil ? "This Mac doesn't report its power draw." : "Working out the daily energy use."
        }
        return "Around the clock at this rate: \(Format.kWh(cost.kWhPerDay)) kWh a day, "
            + "\(Format.money(cost.costPerMonth)) a month at \(Format.money(cost.pricePerKWh))/kWh."
    }
}

/// A ring split into where the watts go, the total in the middle.
private struct PowerDial: View {
    let total: Double?
    let breakdown: PowerBreakdown?
    let revealed: Bool

    private let line: CGFloat = 12
    /// Space between segments, as a fraction of the ring.
    private let gap = 0.012

    var body: some View {
        ZStack {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: line)
                ForEach(segments, id: \.kind) { seg in
                    Circle()
                        .trim(from: seg.start, to: seg.end)
                        .rotation(.degrees(-90))
                        .stroke(seg.kind.color.gradient, style: StrokeStyle(lineWidth: line, lineCap: .butt))
                }
            }
            .animation(.spring(duration: 0.9, bounce: 0.15), value: segments)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    RollingText(text: total.map { Format.watts($0) } ?? "—", distance: 15)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    if total != nil {
                        Text("W")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "bolt.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.inflow)
            }
            .animation(.numberChange, value: total)
        }
        .padding(line / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(total.map { "Using \(Format.watts($0)) watts" } ?? "Power draw unknown")
    }

    private struct Segment: Equatable {
        let kind: PowerBreakdown.Kind
        let start: Double
        let end: Double
    }

    /// Segments in order around the ring. Before the card has landed they're all collapsed at the top.
    private var segments: [Segment] {
        guard let breakdown, revealed else { return [] }
        let visible = breakdown.parts.filter { breakdown.fraction(of: $0) >= 0.005 }
        let gaps = visible.count > 1 ? gap : 0
        var cursor = 0.0
        return visible.map { part in
            let span = breakdown.fraction(of: part)
            defer { cursor += span }
            return Segment(kind: part.kind, start: cursor + gaps / 2, end: max(cursor + gaps / 2, cursor + span - gaps / 2))
        }
    }
}

/// "Cool" / "Warm" / "Hot" / "Critical", from the Mac's own thermal state.
private struct ThermalPill: View {
    let level: ThermalLevel

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
            Text(level.word)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
        .help("macOS's thermal state. Warm or hotter means it may slow the chip to cool down.")
    }

    private var symbol: String {
        switch level {
        case .nominal: "thermometer.low"
        case .fair: "thermometer.medium"
        case .serious, .critical: "thermometer.high"
        }
    }

    private var tint: Color {
        switch level {
        case .nominal: Palette.charge
        case .fair: Palette.charger
        case .serious, .critical: Palette.discharge
        }
    }
}

// MARK: - Legend

/// One line per slice of the dial: color, name, watts.
struct BreakdownLegend: View {
    let breakdown: PowerBreakdown?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PowerBreakdown.Kind.allCases, id: \.self) { kind in
                if let part = breakdown?.parts.first(where: { $0.kind == kind }) {
                    item(kind, watts: part.watts)
                        .frame(maxWidth: .infinity)
                        .help(kind.help)
                }
            }
        }
        .padding(.vertical, 7)
        .tileBackground()
        .accessibilityElement(children: .combine)
    }

    private func item(_ kind: PowerBreakdown.Kind, watts: Double) -> some View {
        VStack(spacing: 1) {
            HStack(spacing: 4) {
                Circle().fill(kind.color).frame(width: 6, height: 6)
                Text(kind.title.uppercased())
                    .font(.system(size: 8.5, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                RollingText(text: Format.watts(watts), distance: 6)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("W")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Tiles

/// CPU and GPU, then fan and temperatures.
struct DesktopTiles: View {
    let reading: PowerSnapshot

    private var d: DesktopReading? { reading.desktop }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                MetricTile(title: "Power", symbol: "bolt.fill", tint: Palette.inflow,
                           value: reading.systemLoadW.map { .number(Format.watts($0), unit: "W") } ?? .unavailable,
                           caption: "whole Mac")
                .help("Measured inside the Mac, after its built-in power supply. The wall outlet sees a little more.")
                MetricTile(title: "CPU", symbol: "cpu", tint: Palette.system, value: cpu,
                           caption: d?.cpuCores.map { "\($0) cores" })
                MetricTile(title: "GPU", symbol: "square.stack.3d.up.fill", tint: Palette.charger, value: gpu, caption: "graphics")
            }
            HStack(spacing: 8) {
                MetricTile(title: "Fan", symbol: "fan.fill", tint: Palette.time, value: fan, caption: fanCaption)
                MetricTile(title: "Chip", symbol: "thermometer.medium", tint: Palette.discharge, value: chip,
                           caption: (d?.chipSensorCount ?? 0) > 1 ? "hottest of \(d?.chipSensorCount ?? 0)" : nil)
                MetricTile(title: "SSD", symbol: "internaldrive.fill", tint: Palette.accessory,
                           value: d?.ssdTemperatureC.map { .number(String(format: "%.0f", $0), unit: "°C") } ?? waiting,
                           caption: "storage")
            }
        }
    }

    /// Nothing yet because the card just opened, versus nothing because this Mac doesn't have it.
    private var waiting: TileValue { d == nil ? .text("Measuring…") : .unavailable }

    private var cpu: TileValue {
        if let load = d?.cpuLoad { return .number(String(format: "%.0f", load), unit: "%") }
        return d == nil || d?.cpuCores != nil ? .text("Measuring…") : .unavailable
    }

    private var gpu: TileValue {
        if let w = d?.gpuW { return .number(Format.watts(w), unit: "W") }
        return d == nil || d?.gpuSupported == true ? .text("Measuring…") : .unavailable
    }

    private var fan: TileValue {
        guard let d else { return .text("Measuring…") }
        guard let f = d.fan else { return .unavailable }
        return .number(Format.rpm(f.rpm), unit: "rpm")
    }

    private var fanCaption: String? {
        guard let f = d?.fan else { return nil }
        if let max = f.maxRPM, max > 0 { return "of \(Format.rpm(max)) max" }
        return f.count > 1 ? "\(f.count) fans" : nil
    }

    private var chip: TileValue {
        d?.chipTemperatureC.map { .number(String(format: "%.0f", $0), unit: "°C") } ?? waiting
    }
}
