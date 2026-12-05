import SwiftUI

/// The three to five apps drawing the most power right now, from the kernel's per-process energy
/// billing. On battery the heading says battery; on the adapter it says energy. Same numbers.
/// On a desktop it's "energy impact": each app's watts and its share of the whole Mac's draw.
struct TopUsersView: View {
    @ObservedObject var meter: EnergyMeter
    let reading: PowerSnapshot

    private var onBattery: Bool { reading.externalConnected == false }
    private var runtime: BatteryRuntime? { BatteryRuntime(reading) }
    private var tint: Color { onBattery ? Palette.discharge : reading.isDesktop ? Palette.system : Palette.inflow }

    private var heading: String {
        if reading.isDesktop { return "ENERGY IMPACT BY APP" }
        return onBattery ? "USING THE MOST BATTERY" : "USING THE MOST ENERGY"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(heading)
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let total = meter.totalWatts {
                    Text("apps \(Format.watts(total)) W")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }
            if let runtime {
                runtimeLine(runtime)
            }
            if meter.top.isEmpty {
                Text("Measuring…")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                let peak = meter.top.first?.watts ?? 1
                ForEach(meter.top) { app in
                    row(app, fraction: peak > 0 ? app.watts / peak : 0, trailing: trailing(for: app))
                        .help(detail(for: app))
                }
            }
        }
        .animation(.numberChange, value: meter.top.map(\.id))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .tileBackground()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    /// "Under 5% in about 1 h 12 min at this rate", or, on the adapter, what would happen if the cable came out.
    private func runtimeLine(_ runtime: BatteryRuntime) -> some View {
        HStack(spacing: 6) {
            Image(systemName: runtime.isBelowFloor ? "battery.0percent" : runtime.onBattery ? "battery.25percent" : "powerplug.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(runtime.isBelowFloor ? Palette.discharge : tint)
            Text(runtimeText(runtime))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .animation(.numberChange, value: runtimeText(runtime))
        .padding(.bottom, 2)
    }

    private func runtimeText(_ runtime: BatteryRuntime) -> String {
        let floor = Int(BatteryRuntime.lowPercent)
        if runtime.isBelowFloor { return "Below \(floor)% now." }
        let time = Format.durationPhrase(minutes: runtime.minutesToLow)
        // On the adapter this is a what-if, and it has to read like one.
        return runtime.onBattery
            ? "Under \(floor)% in about \(time) at this rate."
            : "On the adapter. If you unplugged, the battery would last about \(time) before \(floor)% at this draw."
    }

    /// The last column: minutes the battery would gain on a laptop, share of the Mac's draw on a desktop.
    private func trailing(for app: EnergyMeter.AppEnergy) -> String {
        if reading.isDesktop {
            guard let total = reading.systemLoadW, total > 0 else { return "" }
            let share = app.watts / total * 100
            return share < 1 ? "<1%" : String(format: "%.0f%%", min(100, share))
        }
        return runtime?.minutesSaved(byRemoving: app.watts).map { "+\($0) min" } ?? ""
    }

    private func detail(for app: EnergyMeter.AppEnergy) -> String {
        var parts = ["\(app.name): \(Format.watts(app.watts)) W", String(format: "CPU %.0f%%", app.cpuPercent),
                     String(format: "%.0f wakeups/s", app.wakeupsPerSecond)]
        if reading.isDesktop, let total = reading.systemLoadW, total > 0 {
            parts.append("share of the Mac's \(Format.watts(total)) W")
        } else if runtime != nil {
            parts.append("+min: time gained before \(Int(BatteryRuntime.lowPercent))% if it were closed")
        }
        return parts.joined(separator: " · ")
    }

    private func row(_ app: EnergyMeter.AppEnergy, fraction: Double, trailing: String) -> some View {
        HStack(spacing: 8) {
            Group {
                if let icon = app.icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "gearshape.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            Text(app.name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            // Share of the top app's draw.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule().fill(tint.opacity(0.85)).frame(width: max(3, geo.size.width * fraction))
                }
            }
            .frame(width: 48, height: 4)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                RollingText(text: Format.watts(app.watts), distance: 6)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("W")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 38, alignment: .trailing)
            // Laptop: minutes the battery would gain if this app were closed. Desktop: share of the draw.
            Text(trailing)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: 18)
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if let runtime { parts.append(runtimeText(runtime)) }
        if meter.top.isEmpty {
            parts.append("Measuring which apps use the most power")
        } else {
            let list = meter.top.map { "\($0.name) \(Format.watts($0.watts)) watts" }.joined(separator: ", ")
            parts.append((reading.isDesktop ? "Energy impact by app: " : onBattery ? "Using the most battery: " : "Using the most energy: ") + list)
        }
        return parts.joined(separator: " ")
    }
}
