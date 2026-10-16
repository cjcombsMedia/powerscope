import SwiftUI

/// Text whose changed characters roll in, like `.contentTransition(.numericText)`: the old character
/// slides out the top, the new one slides up from below with a blur, staggered left to right.
///
/// It exists because `.numericText` moves every rolled digit about a pixel past its resting place
/// and back after it lands (measured from screen recordings, with any animation curve). That reads as
/// the number shifting after it changes. Here each character rides a plain ease curve straight to
/// rest, and its resting state is exactly the static text, so nothing moves once the roll ends.
struct RollingText: View {
    let text: String
    /// How far a character travels in and out, in points. About half the font size looks right.
    var distance: CGFloat = 8
    /// Roll downward instead (new characters drop in from above), for values that are falling.
    var countsDown = false

    static let animation = Animation.easeInOut(duration: 0.35)
    static let stagger = 0.04

    var body: some View {
        let chars = Array(text)
        // Slots are numbered from the end, so decimals stay put when a digit is added in front.
        let slots = chars.enumerated().map { Slot(id: chars.count - 1 - $0.offset, char: $0.element, order: $0.offset) }
        HStack(spacing: 0) {
            ForEach(slots) { slot($0.char, order: $0.order) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private func slot(_ char: Character, order: Int) -> some View {
        ZStack {
            Text(String(char))
                .id(char)
                .transition(.roll(by: countsDown ? -distance : distance))
        }
        .animation(Self.animation.delay(Double(order) * Self.stagger), value: char)
    }
}

private struct Slot: Identifiable {
    let id: Int
    let char: Character
    let order: Int
}

/// Resting values are exactly zero offset, full opacity and no blur, so a finished roll is
/// pixel-identical to plain text.
private struct Roll: ViewModifier {
    let y: CGFloat
    let away: Double      // 0 = at rest, 1 = fully rolled out

    func body(content: Content) -> some View {
        content
            .offset(y: y)
            .opacity(1 - away)
            .blur(radius: 2.5 * away)
    }
}

private extension AnyTransition {
    /// In from `distance` below (or above, if negative), out the opposite way.
    static func roll(by distance: CGFloat) -> AnyTransition {
        .asymmetric(insertion: .modifier(active: Roll(y: distance, away: 1), identity: Roll(y: 0, away: 0)),
                    removal: .modifier(active: Roll(y: -distance, away: 1), identity: Roll(y: 0, away: 0)))
    }
}
