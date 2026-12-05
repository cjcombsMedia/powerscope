import Foundation

enum Format {
    static let minus = "\u{2212}"

    /// "7.1", "22.3", "140". No unit.
    static func watts(_ w: Double) -> String {
        let a = abs(w)
        return a >= 100 ? String(format: "%.0f", a) : String(format: "%.1f", a)
    }

    /// Adapter ratings: "70", "7.5".
    static func rating(_ w: Double) -> String {
        w.rounded() == w ? String(format: "%.0f", w) : String(format: "%.1f", w)
    }

    /// "+40.1" / "−15.1". Idle shows "0.0" with no sign.
    static func signedWatts(_ w: Double) -> String {
        if abs(w) < 0.05 { return "0.0" }
        return (w > 0 ? "+" : minus) + watts(w)
    }

    /// (value, unit): "52" "min", or "1:42" "h".
    static func duration(minutes: Int) -> (String, String) {
        minutes < 60 ? ("\(minutes)", "min") : (String(format: "%d:%02d", minutes / 60, minutes % 60), "h")
    }

    /// "1 h 42 min" for sentences.
    static func durationPhrase(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// "5 V", "15 V", "4.75 V"
    static func volts(_ v: Double) -> String { trimmed(v) + " V" }

    /// "1.5 A", "3 A", "3.25 A"
    static func amps(_ a: Double) -> String { trimmed(a) + " A" }

    /// "$3.01" in the Mac's currency. Whole units from 100 up: "$142".
    static func money(_ amount: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = .current
        if amount >= 100 { f.maximumFractionDigits = 0 }
        return f.string(from: NSNumber(value: amount)) ?? String(format: "%.2f", amount)
    }

    /// "0.55" kWh, "12.4", "131".
    static func kWh(_ value: Double) -> String {
        value >= 100 ? String(format: "%.0f", value) : value >= 10 ? String(format: "%.1f", value) : String(format: "%.2f", value)
    }

    /// "1,000", "4,900": fan speeds, grouped like the Mac's locale groups numbers.
    static func rpm(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: (value / 10).rounded() * 10)) ?? "\(Int(value))"
    }

    private static func trimmed(_ value: Double) -> String {
        var s = String(format: "%.2f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}
