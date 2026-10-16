import SwiftUI

enum TileValue: Equatable {
    case number(String, unit: String?)
    case text(String)        // "Calculating…"
    case dash                // known to be nothing (not plugged in)
    case unavailable         // this Mac doesn't report it

    static let unavailableText = "Not available on this Mac"
}

private struct TileBackground: ViewModifier {
    var radius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
    }
}

extension View {
    func tileBackground(radius: CGFloat = 12) -> some View { modifier(TileBackground(radius: radius)) }
}

struct MetricTile: View {
    let title: String
    let symbol: String
    let tint: Color
    let value: TileValue
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(tint.gradient)
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            switch value {
            case .number(let number, let unit):
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(number)
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if let unit {
                        Text(unit)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                captionView
            case .text(let text):
                Text(text)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 3)
                captionView
            case .dash:
                Text("—")
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                captionView
            case .unavailable:
                Text(TileValue.unavailableText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(.smooth(duration: 0.5), value: value)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .tileBackground()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var captionView: some View {
        if let caption {
            Text(caption)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }
}

// MARK: - Connection badge

/// Which port the power is coming in on, and from what.
struct ConnectionBadge: View {
    let reading: PowerSnapshot

    var body: some View {
        HStack(spacing: 12) {
            PortGlyph(kind: connected ? reading.port?.kind : nil, connected: connected, ledColor: ledColor)
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let note {
                    Text(note)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if let max = reading.port?.negotiatedW, connected {
                VStack(spacing: 0) {
                    Text(Format.rating((max * 10).rounded() / 10))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("W max")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(Palette.charger.opacity(0.14)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .tileBackground()
        .accessibilityElement(children: .combine)
    }

    private var connected: Bool { reading.externalConnected == true }

    private var title: String {
        guard reading.externalConnected != false else { return "Not plugged in" }
        guard let port = reading.port else { return reading.adapter == nil ? "Power source" : "Power adapter connected" }
        if let index = port.controllerIndex { return "Port index \(index)" }
        switch port.kind {
        case .magSafe: return port.typeName
        case .usbC, .other: return port.number.map { "\(port.typeName) · Port \($0)" } ?? port.typeName
        }
    }

    private var subtitle: String? {
        guard reading.externalConnected != false else { return "Running on the battery" }
        var parts: [String] = []
        if let name = reading.adapter?.name {
            parts.append(name)
        } else if let w = reading.adapter?.ratedW {
            parts.append("\(Format.rating(w)) W \(reading.port.map { $0.kind == .other ? "" : $0.typeName + " " } ?? "")power source")
        }
        if reading.adapter?.isWireless == true { parts.append("wireless") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var note: String? {
        guard reading.externalConnected != false else { return nil }
        guard let port = reading.port else { return "This Mac doesn't report which port is charging." }
        var lines: [String] = []
        if let v = port.negotiatedVoltage, let a = port.negotiatedCurrent {
            lines.append("Negotiated \(Format.volts(v)) × \(Format.amps(a))" + (port.sourceName.map { " (\($0))" } ?? ""))
        }
        if port.controllerIndex != nil {
            lines.append("Controller index only. macOS doesn't say which physical port.")
        } else if !port.isOnlyPortOfKind {
            lines.append("Port number from macOS. Its position on the case isn't reported.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Like the light on a MagSafe plug: amber while charging, green when it isn't.
    private var ledColor: Color {
        reading.state == .charging ? Color(red: 1, green: 0.62, blue: 0.1) : Color(red: 0.25, green: 0.9, blue: 0.4)
    }
}

/// A drawn connector: MagSafe (flat pill with its status light) or a USB-C port.
private struct PortGlyph: View {
    let kind: PowerPort.Kind?
    let connected: Bool
    let ledColor: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(connected ? 0.3 : 0.08), tint.opacity(connected ? 0.1 : 0.03)],
                                     center: .topLeading, startRadius: 0, endRadius: 46))
            Circle().strokeBorder(tint.opacity(connected ? 0.45 : 0.15), lineWidth: 1)
            switch kind {
            case .magSafe?:
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 24, height: 9)
                        .overlay(Capsule().strokeBorder(.black.opacity(0.25), lineWidth: 0.5))
                    Circle()
                        .fill(ledColor)
                        .frame(width: 3.5, height: 3.5)
                        .shadow(color: ledColor, radius: 2.5)
                        .padding(.leading, 4)
                }
                .overlay(alignment: .trailing) {
                    Capsule().fill(Color(white: 0.6)).frame(width: 7, height: 3).offset(x: 6)
                }
                .offset(x: -2)
            case .usbC?:
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(tint, lineWidth: 2)
                        .frame(width: 24, height: 10)
                    Capsule()
                        .fill(tint)
                        .frame(width: 13, height: 2.5)
                }
            case .other?, nil:
                Image(systemName: connected ? "powerplug.fill" : "powerplug")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(connected ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.tertiary))
            }
        }
    }

    private var tint: Color { connected ? Palette.inflow : .secondary }
}

// MARK: - Health strip

struct HealthStrip: View {
    let reading: PowerSnapshot

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            item(symbol: "arrow.triangle.2.circlepath", tint: Palette.system, title: "Cycles",
                 value: reading.cycleCount.map { "\($0)" },
                 detail: reading.designCycleCount.map { "of \($0) rated" })
            divider
            item(symbol: "heart.fill", tint: Color(red: 1, green: 0.35, blue: 0.5), title: "Health",
                 // The gauge's full-charge estimate can drift past design capacity on a new battery.
                 // Cap the percentage like macOS does; the mAh line keeps the raw numbers.
                 value: reading.healthPercent.map { String(format: "%.1f%%", min(100, $0)) },
                 detail: capacityDetail)
            divider
            item(symbol: "thermometer.medium", tint: Palette.discharge, title: "Temp",
                 value: reading.temperatureC.map { String(format: "%.1f °C", $0) },
                 detail: reading.temperatureF.map { String(format: "%.1f °F", $0) })
        }
        .padding(.vertical, 9)
        .tileBackground()
    }

    private var capacityDetail: String? {
        guard let full = reading.fullChargeCapacity, let design = reading.designCapacity else { return nil }
        return "\(full) / \(design) mAh"
    }

    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 0.5, height: 40).padding(.top, 2)
    }

    private func item(symbol: String, tint: Color, title: String, value: String?, detail: String?) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(tint.gradient)
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
            }
            if let value {
                Text(value)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.smooth(duration: 0.5), value: value)
                if let detail {
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            } else {
                Text(TileValue.unavailableText)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}
