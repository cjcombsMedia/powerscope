import AppKit

/// The menu bar battery: an outline in the menu bar's text color, a fill in the charge color,
/// and a bolt (charging) or plug (plugged in, not charging) knocked out of the middle.
/// Not a template image, so the menu bar keeps the color. A small shield after the battery means
/// macOS is limiting the charge to protect it.
///
/// The percentage is drawn into the same image rather than set as the button's title. AppKit places
/// a title and an image separately, and on a 1x display with a 24 pt menu bar the two ended up 2 px
/// apart. Here the digits are centered on the battery's body and snapped to whole pixels for each
/// scale, so they line up on every display.
enum BatteryGlyph {
    enum Overlay: Equatable { case none, bolt, plug }

    static let size = NSSize(width: 27, height: 13)
    static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private static let labelGap: CGFloat = 4
    private static let shieldGap: CGFloat = 3
    /// The vertical center of the battery body (see `body` in `draw`).
    private static let bodyCenterY: CGFloat = 6.5

    static func image(percent: Double?, fill: NSColor, overlay: Overlay, label: String? = nil,
                      limited: Bool = false, appearance: NSAppearance) -> NSImage {
        let shield = limited ? shieldImage : nil
        let shieldWidth = shield.map { ceil($0.size.width) + shieldGap } ?? 0
        return render(glyphWidth: size.width + shieldWidth, label: label, appearance: appearance) {
            draw(percent: percent, fill: fill, overlay: overlay)
            if let shield {
                let s = shield.size
                shield.draw(in: NSRect(x: size.width + shieldGap, y: bodyCenterY - s.height / 2, width: s.width, height: s.height))
            }
        }
    }

    /// A desktop Mac's icon: an open ring around a bolt (the app icon's shape), in the menu bar's
    /// text color, with the watts beside it. Same label alignment as the battery.
    static func desktopImage(label: String?, appearance: NSAppearance) -> NSImage {
        render(glyphWidth: 13, label: label, appearance: appearance) {
            let ink = NSColor.labelColor
            let center = NSPoint(x: 6.5, y: bodyCenterY)
            let ring = NSBezierPath()
            // Open at the top right, like the icon's charge ring.
            ring.appendArc(withCenter: center, radius: 5.6, startAngle: 50, endAngle: 410 - 70)
            ring.lineWidth = 1.3
            ring.lineCapStyle = .round
            ink.withAlphaComponent(0.55).setStroke()
            ring.stroke()
            ink.withAlphaComponent(1).setFill()
            boltPath(in: NSRect(x: center.x - 3.2, y: center.y - 4.4, width: 6.4, height: 8.8)).fill()
        }
    }

    /// Draws `label` and then the glyph to its right into one image with 1x, 2x and 3x representations.
    private static func render(glyphWidth: CGFloat, label: String?, appearance: NSAppearance,
                               glyph: () -> Void) -> NSImage {
        let textWidth = label.map { ceil(($0 as NSString).size(withAttributes: [.font: labelFont]).width) } ?? 0
        let glyphX = label == nil ? 0 : textWidth + labelGap
        let total = NSSize(width: glyphX + glyphWidth, height: size.height)
        let image = NSImage(size: total)
        for scale in [1, 2, 3] as [CGFloat] {
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(total.width * scale),
                                             pixelsHigh: Int(total.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0, bitsPerPixel: 0) else { continue }
            rep.size = total
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            appearance.performAsCurrentDrawingAppearance {
                if let label { drawLabel(label) }
                let shift = NSAffineTransform()
                shift.translateX(by: glyphX, yBy: 0)
                shift.concat()
                glyph()
            }
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        image.isTemplate = false
        return image
    }

    private static var shieldImage: NSImage? {
        let style = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white, .systemGreen]))
        return NSImage(systemSymbolName: ChargeLimits.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(style)
    }

    /// "85%", with the text's ink centered on the battery body. The baseline is rounded to a whole
    /// point, which is a whole pixel at every scale, so 1x and Retina draw it in the same place.
    /// (Rounding per scale put it 2.0 pt up at 1x but 2.5 pt at 2x.)
    private static func drawLabel(_ label: String) {
        let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.labelColor.withAlphaComponent(1)]
        let ink = (label as NSString).boundingRect(with: .zero, options: [.usesDeviceMetrics], attributes: attributes)
        let baseline = (bodyCenterY - ink.midY).rounded()
        // draw(at:) takes the bottom of the line box, which sits `descender` below the baseline.
        (label as NSString).draw(at: NSPoint(x: 0, y: baseline + labelFont.descender), withAttributes: attributes)
    }

    private static func draw(percent: Double?, fill: NSColor, overlay: Overlay) {
        let ink = NSColor.labelColor
        let body = NSRect(x: 0.5, y: 0.5, width: 23.5, height: 12)
        let outline = NSBezierPath(roundedRect: body, xRadius: 3.8, yRadius: 3.8)
        outline.lineWidth = 1
        ink.withAlphaComponent(0.5).setStroke()
        outline.stroke()

        ink.withAlphaComponent(0.5).setFill()
        NSBezierPath(roundedRect: NSRect(x: 24.7, y: 4.25, width: 1.9, height: 4.5), xRadius: 0.9, yRadius: 0.9).fill()

        if let percent {
            let inner = body.insetBy(dx: 2, dy: 2)
            let fraction = (percent / 100).clamped(to: 0...1)
            // Keep a sliver visible near empty, so a nearly flat battery still shows red.
            let width = max(fraction > 0 ? 2 : 0, inner.width * fraction)
            fill.setFill()
            NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: width, height: inner.height),
                         xRadius: 1.8, yRadius: 1.8).fill()
        }

        switch overlay {
        case .none:
            break
        case .bolt:
            knockout(boltPath(in: NSRect(x: body.midX - 3.6, y: body.minY + 0.9, width: 7.2, height: 10.2)), ink: ink)
        case .plug:
            knockout(plugPath(in: NSRect(x: body.midX - 3.4, y: body.minY + 1.3, width: 6.8, height: 9.4)), ink: ink)
        }
    }

    /// Cuts a halo out of whatever is under the glyph, then fills the glyph, like the system battery.
    private static func knockout(_ path: NSBezierPath, ink: NSColor) {
        guard let ctx = NSGraphicsContext.current else { return }
        ctx.saveGraphicsState()
        ctx.compositingOperation = .destinationOut
        path.lineWidth = 2.2
        path.lineJoinStyle = .round
        NSColor.black.setStroke()
        path.stroke()
        ctx.restoreGraphicsState()
        ink.withAlphaComponent(1).setFill()
        path.fill()
    }

    private static func boltPath(in r: NSRect) -> NSBezierPath {
        let points: [(CGFloat, CGFloat)] = [(0.64, 1.0), (0.05, 0.43), (0.45, 0.43), (0.34, 0.0), (0.95, 0.59), (0.55, 0.59)]
        let path = NSBezierPath()
        for (i, p) in points.enumerated() {
            let pt = NSPoint(x: r.minX + p.0 * r.width, y: r.minY + p.1 * r.height)
            i == 0 ? path.move(to: pt) : path.line(to: pt)
        }
        path.close()
        return path
    }

    /// A two-prong plug, prongs up, with a short cord.
    private static func plugPath(in r: NSRect) -> NSBezierPath {
        let w = r.width, h = r.height
        let path = NSBezierPath()
        let head = NSRect(x: r.minX, y: r.minY + h * 0.30, width: w, height: h * 0.38)
        path.append(NSBezierPath(roundedRect: head, xRadius: w * 0.22, yRadius: w * 0.22))
        let prong = w * 0.16
        path.append(NSBezierPath(rect: NSRect(x: r.minX + w * 0.22, y: head.maxY - 0.2, width: prong, height: h * 0.32)))
        path.append(NSBezierPath(rect: NSRect(x: r.maxX - w * 0.22 - prong, y: head.maxY - 0.2, width: prong, height: h * 0.32)))
        path.append(NSBezierPath(rect: NSRect(x: r.midX - w * 0.1, y: r.minY, width: w * 0.2, height: head.minY - r.minY + 0.2)))
        return path
    }
}
