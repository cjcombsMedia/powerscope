import SwiftUI

/// The three to five apps drawing the most power right now, from the kernel's per-process energy
/// billing. On battery the heading says battery; on the adapter it says energy. Same numbers.
struct TopUsersView: View {
    @ObservedObject var meter: EnergyMeter
    let onBattery: Bool

    private var tint: Color { onBattery ? Palette.discharge : Palette.inflow }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(onBattery ? "USING THE MOST BATTERY" : "USING THE MOST ENERGY")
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
            if meter.top.isEmpty {
                Text("Measuring…")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                let peak = meter.top.first?.watts ?? 1
                ForEach(meter.top) { app in
                    row(app, fraction: peak > 0 ? app.watts / peak : 0)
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

    private func row(_ app: EnergyMeter.AppEnergy, fraction: Double) -> some View {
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
            .frame(width: 64, height: 4)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                RollingText(text: Format.watts(app.watts), distance: 6)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("W")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 38, alignment: .trailing)
        }
        .frame(height: 18)
    }

    private var accessibilitySummary: String {
        guard !meter.top.isEmpty else { return "Measuring which apps use the most power" }
        let list = meter.top.map { "\($0.name) \(Format.watts($0.watts)) watts" }.joined(separator: ", ")
        return (onBattery ? "Using the most battery: " : "Using the most energy: ") + list
    }
}
