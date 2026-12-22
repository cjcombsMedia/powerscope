import SwiftUI

/// The big ring: fill and color follow the charge thresholds. While charging, a spark runs
/// along the filled arc.
struct BatteryGauge: View {
    let percent: Double?
    let color: Color
    let state: PowerState
    /// False while the card is still flying out; the ring fills once it lands.
    let revealed: Bool
    /// macOS's charge limit, marked on the ring.
    var limit: Int? = nil

    private let line: CGFloat = 12

    var body: some View {
        let fraction = revealed ? ((percent ?? 0) / 100).clamped(to: 0...1) : 0
        ZStack {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: line)
                if fraction > 0.004 {
                    arc(fraction)
                        .stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .blur(radius: 7)
                    arc(fraction)
                        .stroke(AngularGradient(colors: [color.opacity(0.6), color], center: .center,
                                                startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * max(fraction, 0.02))),
                                style: StrokeStyle(lineWidth: line, lineCap: .round))
                }
                if let limit, revealed {
                    let at = Double(limit) / 100
                    Circle().trim(from: at - 0.005, to: at + 0.005).rotation(.degrees(-90))
                        .stroke(Color.primary.opacity(0.75), style: StrokeStyle(lineWidth: line, lineCap: .butt))
                }
                if state == .charging && revealed {
                    ChargingSpark(fraction: fraction, line: line)
                }
            }
            // The spring is for the ring only; on the digits it made them overshoot.
            .animation(.spring(duration: 0.9, bounce: 0.15), value: fraction)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    RollingText(text: percent.map { "\(Int($0.rounded()))" } ?? "—", distance: 15,
                                countsDown: state == .onBattery || state == .drainingOnAdapter)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    if percent != nil {
                        Text("%")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
            }
            .animation(.numberChange, value: percent)
        }
        .padding(line / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(percent.map { "\(Int($0.rounded())) percent" } ?? "unknown")\(limit.map { ", charge limit \($0) percent" } ?? "")")
    }

    private func arc(_ fraction: Double) -> some Shape {
        Circle().trim(from: 0, to: fraction).rotation(.degrees(-90))
    }

    private var symbol: String {
        switch state {
        case .charging: "bolt.fill"
        case .holding, .full, .drainingOnAdapter, .noBattery: "powerplug.fill"
        case .onBattery: "battery.75percent"
        case .unknown: "ellipsis"
        }
    }

    private var tint: Color {
        switch state {
        case .charging: Palette.charge
        case .drainingOnAdapter, .onBattery: Palette.discharge
        default: .secondary
        }
    }
}

/// A bright point that sweeps from the top of the ring to the end of the fill, over and over.
private struct ChargingSpark: View {
    let fraction: Double
    let line: CGFloat

    /// Room around the ring so the glow isn't cut off at the edge of the canvas.
    private var margin: CGFloat { line * 2 }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            Canvas { ctx, size in
                guard fraction > 0.03 else { return }
                let period = 2.2
                let u = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                let angle = (-90 + 360 * fraction * u) * .pi / 180
                let radius = min(size.width, size.height) / 2 - margin
                let p = CGPoint(x: size.width / 2 + cos(angle) * radius, y: size.height / 2 + sin(angle) * radius)
                let fade = sin(u * .pi)
                ctx.drawLayer { glow in
                    glow.addFilter(.blur(radius: 4))
                    glow.fill(Path(ellipseIn: CGRect(x: p.x - line, y: p.y - line, width: line * 2, height: line * 2)),
                              with: .color(.white.opacity(0.45 * fade)))
                }
                let core = line * 0.3
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - core, y: p.y - core, width: core * 2, height: core * 2)),
                         with: .color(.white.opacity(0.95 * fade)))
            }
        }
        .padding(-margin)
        .allowsHitTesting(false)
    }
}
