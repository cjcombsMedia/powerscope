import AppKit
import SwiftUI
import ServiceManagement

enum AnimationStyle: String, CaseIterable, Identifiable {
    case genie, spring

    var id: Self { self }

    var title: String {
        switch self {
        case .genie: "Genie"
        case .spring: "Spring"
        }
    }
}

/// User settings, persisted in UserDefaults. Launch at Login is read from SMAppService, which
/// owns that state (the user can also change it in System Settings).
@MainActor
final class AppSettings: ObservableObject {
    static let pollChoices: [Double] = [1, 2, 3, 5, 10]

    private enum Key {
        static let poll = "pollInterval"
        static let greenAbove = "greenAbove"
        static let redBelow = "redBelow"
        static let showPercentage = "showPercentage"
        static let animation = "animationStyle"
        static let electricityPrice = "electricityPricePerKWh"
    }

    /// The price a desktop's cost projection uses, in the local currency per kWh.
    static let priceRange: ClosedRange<Double> = 0.01...2

    private let defaults: UserDefaults

    @Published var pollInterval: Double {
        didSet { defaults.set(pollInterval, forKey: Key.poll) }
    }
    @Published var colors: ChargeColors {
        didSet {
            defaults.set(colors.greenAbove, forKey: Key.greenAbove)
            defaults.set(colors.redBelow, forKey: Key.redBelow)
        }
    }
    @Published var showPercentage: Bool {
        didSet { defaults.set(showPercentage, forKey: Key.showPercentage) }
    }
    @Published var animationStyle: AnimationStyle {
        didSet { defaults.set(animationStyle.rawValue, forKey: Key.animation) }
    }
    @Published var electricityPrice: Double {
        didSet { defaults.set(electricityPrice, forKey: Key.electricityPrice) }
    }
    @Published private(set) var loginStatus: SMAppService.Status = .notRegistered

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let poll = defaults.double(forKey: Key.poll)
        pollInterval = Self.pollChoices.contains(poll) ? poll : 2
        var colors = ChargeColors.standard
        if defaults.object(forKey: Key.greenAbove) != nil { colors.greenAbove = defaults.double(forKey: Key.greenAbove) }
        if defaults.object(forKey: Key.redBelow) != nil { colors.redBelow = defaults.double(forKey: Key.redBelow) }
        self.colors = colors
        showPercentage = defaults.object(forKey: Key.showPercentage) as? Bool ?? true
        animationStyle = AnimationStyle(rawValue: defaults.string(forKey: Key.animation) ?? "") ?? .genie
        let price = defaults.double(forKey: Key.electricityPrice)
        electricityPrice = Self.priceRange.contains(price) ? price : EnergyCost.defaultPricePerKWh
        refreshLoginStatus()
    }

    var launchesAtLogin: Bool { loginStatus == .enabled || loginStatus == .requiresApproval }

    func refreshLoginStatus() {
        loginStatus = SMAppService.mainApp.status
    }

    /// Returns an error message if macOS refused.
    @discardableResult
    func setLaunchAtLogin(_ enabled: Bool) -> String? {
        defer { refreshLoginStatus() }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Moves the green threshold, keeping it at least `minimumGap` above red.
    func setGreenAbove(_ value: Double) {
        var c = colors
        c.greenAbove = value.clamped(to: ChargeColors.greenRange)
        if c.redBelow > c.greenAbove - ChargeColors.minimumGap { c.redBelow = c.greenAbove - ChargeColors.minimumGap }
        colors = c
    }

    /// Moves the red threshold, keeping it at least `minimumGap` below green.
    func setRedBelow(_ value: Double) {
        var c = colors
        c.redBelow = value.clamped(to: ChargeColors.redRange)
        if c.greenAbove < c.redBelow + ChargeColors.minimumGap { c.greenAbove = c.redBelow + ChargeColors.minimumGap }
        colors = c
    }
}
