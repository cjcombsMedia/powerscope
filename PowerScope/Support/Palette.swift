import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Shared by the Mac and iPhone apps.

enum Palette {
    static let inflow = Color(red: 0.16, green: 0.78, blue: 0.76)
    static let system = Color(red: 0.38, green: 0.55, blue: 1.0)
    static let charge = Color.systemGreenCompat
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

/// Charge-level colors, used by the menu bar glyph and the gauge.
/// Green above `greenAbove`, red below `redBelow`, yellow from one to the other (inclusive).
struct ChargeColors: Equatable {
    var greenAbove: Double = 50
    var redBelow: Double = 20

    static let standard = ChargeColors()
    static let greenRange: ClosedRange<Double> = 25...90
    static let redRange: ClosedRange<Double> = 5...45
    static let minimumGap: Double = 5

    func level(for percent: Double) -> ChargeLevel {
        if percent > greenAbove { return .high }
        if percent < redBelow { return .low }
        return .medium
    }
}

enum ChargeLevel {
    case high, medium, low

    #if os(macOS)
    var nsColor: NSColor {
        switch self {
        case .high: .systemGreen
        case .medium: .systemYellow
        case .low: .systemRed
        }
    }

    var color: Color { Color(nsColor: nsColor) }
    #else
    var color: Color {
        switch self {
        case .high: Color(uiColor: .systemGreen)
        case .medium: Color(uiColor: .systemYellow)
        case .low: Color(uiColor: .systemRed)
        }
    }
    #endif
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

extension Color {
    /// The system green on each platform (the charging color).
    static var systemGreenCompat: Color {
        #if os(macOS)
        Color(nsColor: .systemGreen)
        #else
        Color(uiColor: .systemGreen)
        #endif
    }
}
