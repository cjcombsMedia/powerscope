// Written by tools/make-icon.py; edit that, not this.
import CoreGraphics

/// The app icon's shapes as fractions of the tile, so the small in-app icon is the same drawing.
enum BrandMarkGeometry {
    static let stroke: CGFloat = 0.03320
    static let ringRadius: CGFloat = 0.29340
    /// Degrees, 0 at 3 o'clock, clockwise on screen.
    static let arcStart: Double = -90.0
    static let arcSweep: Double = 280.0
    static let bolt: [CGPoint] = [CGPoint(x: 0.53172, y: 0.33887), CGPoint(x: 0.39805, y: 0.52256), CGPoint(x: 0.48867, y: 0.52256), CGPoint(x: 0.46375, y: 0.66113), CGPoint(x: 0.60195, y: 0.47100), CGPoint(x: 0.51133, y: 0.47100)]
    static let boltSoften: CGFloat = 0.01172
    /// Tile gradient, top to bottom, as grey levels: light appearance, then dark.
    static let tileLight: (top: Double, bottom: Double) = (0.17, 0.02)
    static let tileDark: (top: Double, bottom: Double) = (0.14, 0.01)
    /// #F7CA53
    static let accent: (r: Double, g: Double, b: Double) = (0.96863, 0.79216, 0.32549)
}
