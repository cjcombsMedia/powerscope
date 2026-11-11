import SwiftUI

/// What people see the app called. The bundle ID, executable and module keep the short name.
enum Brand {
    static let name = "CJ's PowerScope"
}

/// The app icon, small: the same black tile, white charge ring and yellow bolt as the real icon,
/// drawn from the numbers `tools/make-icon.py` writes into `BrandMarkGeometry`.
struct BrandMark: View {
    var size: CGFloat = 24

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let g = BrandMarkGeometry.self
        let tile = scheme == .dark ? g.tileDark : g.tileLight
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Canvas { ctx, canvas in
            let side = min(canvas.width, canvas.height)
            var ring = Path()
            // On screen (y down) increasing angles run clockwise, which SwiftUI calls `clockwise: false`.
            ring.addArc(center: CGPoint(x: side / 2, y: side / 2), radius: g.ringRadius * side,
                        startAngle: .degrees(g.arcStart), endAngle: .degrees(g.arcStart + g.arcSweep), clockwise: false)
            // Keep the line visible at 24 pt, where the true stroke would be under a point.
            ctx.stroke(ring, with: .color(.white), style: StrokeStyle(lineWidth: max(1.1, g.stroke * side), lineCap: .round))

            var bolt = Path()
            for (i, p) in g.bolt.enumerated() {
                let point = CGPoint(x: p.x * side, y: p.y * side)
                i == 0 ? bolt.move(to: point) : bolt.addLine(to: point)
            }
            bolt.closeSubpath()
            let accent = Color(red: g.accent.r, green: g.accent.g, blue: g.accent.b)
            ctx.fill(bolt, with: .color(accent))
            ctx.stroke(bolt, with: .color(accent), style: StrokeStyle(lineWidth: g.boltSoften * side, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .background(shape.fill(LinearGradient(colors: [Color(white: tile.top), Color(white: tile.bottom)],
                                              startPoint: .top, endPoint: .bottom)))
        // A hairline so the black tile keeps its edge on a dark card.
        .overlay(shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}
