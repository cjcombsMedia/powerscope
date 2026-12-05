import SwiftUI

/// The last five minutes of incoming (adapter) and system (draw) watts. On a desktop, where the
/// two are the same number, the second line is the GPU instead.
struct SparklineView: View {
    let history: [PowerSample]
    let window: TimeInterval
    var desktop = false

    /// The line drawn over the draw: incoming on a laptop, the GPU on a desktop.
    private func second(_ s: PowerSample) -> Double? { desktop ? s.gpuW : s.incomingW }
    private var secondName: String { desktop ? "GPU" : "In" }
    private var secondColor: Color { desktop ? Palette.charger : Palette.inflow }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text("LAST 5 MIN")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if desktop {
                    legend("Draw", Palette.system, available: hasDraw)
                    legend(secondName, secondColor, available: hasIncoming)
                } else {
                    legend(secondName, secondColor, available: hasIncoming)
                    legend("Draw", Palette.system, available: hasDraw)
                }
                if let peak {
                    Text("peak \(Format.watts(peak)) W")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }
            ZStack {
                Canvas { ctx, size in draw(in: &ctx, size: size) }
                if history.count < 2 {
                    Text("Collecting…")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                } else if !hasIncoming && !hasDraw {
                    Text(TileValue.unavailableText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 38)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .tileBackground()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(peak.map { "Power over the last five minutes, peak \(Format.watts($0)) watts" } ?? "Power history")
    }

    private var hasIncoming: Bool { history.contains { second($0) != nil } }
    private var hasDraw: Bool { history.contains { $0.systemLoadW != nil } }

    private var peak: Double? {
        history.flatMap { [second($0), $0.systemLoadW] }.compactMap { $0 }.max()
    }

    private func legend(_ name: String, _ color: Color, available: Bool) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(color.opacity(available ? 1 : 0.3)).frame(width: 10, height: 3)
            Text(available ? name : "\(name) n/a")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize) {
        // Grid: baseline and a midline.
        for f in [0.5, 1.0] {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: size.height * f - 0.5))
            line.addLine(to: CGPoint(x: size.width, y: size.height * f - 0.5))
            ctx.stroke(line, with: .color(.primary.opacity(f == 1 ? 0.12 : 0.06)),
                       style: StrokeStyle(lineWidth: 0.5, dash: f == 1 ? [] : [2, 3]))
        }
        guard history.count >= 2, let end = history.last?.date else { return }
        let start = end.addingTimeInterval(-window)
        let top = max(5, (peak ?? 0) * 1.18)
        func point(_ s: PowerSample, _ w: Double) -> CGPoint {
            CGPoint(x: size.width * CGFloat(s.date.timeIntervalSince(start) / window),
                    y: size.height - 1 - (size.height - 3) * CGFloat(w / top))
        }
        series(in: &ctx, size: size, points: history.compactMap { s in s.systemLoadW.map { point(s, $0) } },
               color: Palette.system, fill: 0.18)
        series(in: &ctx, size: size, points: history.compactMap { s in second(s).map { point(s, $0) } },
               color: secondColor, fill: 0.28)
    }

    private func series(in ctx: inout GraphicsContext, size: CGSize, points: [CGPoint], color: Color, fill: Double) {
        guard points.count >= 2 else { return }
        var line = Path()
        line.move(to: points[0])
        // Gentle smoothing: quadratic curves through the midpoints.
        for i in 1..<points.count {
            let mid = CGPoint(x: (points[i - 1].x + points[i].x) / 2, y: (points[i - 1].y + points[i].y) / 2)
            line.addQuadCurve(to: mid, control: points[i - 1])
        }
        line.addLine(to: points[points.count - 1])
        var area = line
        area.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
        area.addLine(to: CGPoint(x: points[0].x, y: size.height))
        area.closeSubpath()
        ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(fill), color.opacity(0)]),
                                             startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        if let last = points.last {
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(color))
        }
    }
}
