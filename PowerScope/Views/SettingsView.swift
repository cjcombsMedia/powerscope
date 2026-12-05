import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    /// A Mac with no battery: no charge colors; a price for the cost estimate instead.
    var desktop = false
    let done: () -> Void

    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Settings")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                Spacer()
                Button(action: done) {
                    Text("Done")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Palette.system.opacity(0.2)))
                        .foregroundStyle(Palette.system)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }

            section("Refresh every", symbol: "clock.arrow.2.circlepath") {
                Picker("Refresh every", selection: $settings.pollInterval) {
                    ForEach(AppSettings.pollChoices, id: \.self) { Text("\(Int($0)) s").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if desktop {
                section("Electricity price", symbol: "dollarsign.circle.fill") {
                    HStack(spacing: 8) {
                        TextField("Price", value: $settings.electricityPrice,
                                  format: .currency(code: Locale.current.currency?.identifier ?? "USD").precision(.fractionLength(2...3)))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 84)
                            .onSubmit { settings.electricityPrice = settings.electricityPrice.clamped(to: AppSettings.priceRange) }
                        Text("per kWh")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Stepper("Price", value: $settings.electricityPrice, in: AppSettings.priceRange, step: 0.01)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                    Text("From your electricity bill. Starts at \(Format.money(EnergyCost.defaultPricePerKWh)), "
                         + "the US home average for early 2026 (EIA).")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if settings.electricityPrice != EnergyCost.defaultPricePerKWh {
                        Button("Reset to \(Format.money(EnergyCost.defaultPricePerKWh))") {
                            settings.electricityPrice = EnergyCost.defaultPricePerKWh
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                    }
                }
            } else {
                chargeColors
            }

            section("Menu bar", symbol: "menubar.rectangle") {
                Toggle(desktop ? "Show watts next to the icon" : "Show percentage next to the battery", isOn: $settings.showPercentage)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            section("Pop-out animation", symbol: "wand.and.stars") {
                Picker("Pop-out animation", selection: $settings.animationStyle) {
                    ForEach(AnimationStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(settings.animationStyle == .genie ? "Pours out of the menu bar icon, like minimize. Shift-click the icon for slow motion."
                                                       : "Springs out of the icon from 10% size and fades in.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            startup
            footer
        }
        .onAppear { settings.refreshLoginStatus() }
    }

    private var chargeColors: some View {
            section("Charge colors", symbol: "paintpalette.fill") {
                VStack(alignment: .leading, spacing: 8) {
                    ThresholdBar(colors: settings.colors)
                        .frame(height: 8)
                    thresholdRow("Green above", value: settings.colors.greenAbove, color: ChargeLevel.high.color,
                                 range: ChargeColors.greenRange, set: settings.setGreenAbove)
                    thresholdRow("Red below", value: settings.colors.redBelow, color: ChargeLevel.low.color,
                                 range: ChargeColors.redRange, set: settings.setRedBelow)
                    if settings.colors != .standard {
                        Button("Reset to 50% / 20%") { settings.colors = .standard }
                            .buttonStyle(.link)
                            .font(.system(size: 11))
                    }
                }
            }
    }

    private var startup: some View {
            section("Startup", symbol: "power") {
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchesAtLogin },
                    set: { loginError = settings.setLaunchAtLogin($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                if settings.loginStatus == .requiresApproval {
                    Button("Approve in System Settings › Login Items") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                }
                if let loginError {
                    Text(loginError)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.discharge)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            HStack {
                Text("\(Brand.name) \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Quit \(Brand.name)") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileBackground()
    }

    private func thresholdRow(_ title: String, value: Double, color: Color, range: ClosedRange<Double>,
                              set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 11.5))
                .frame(width: 78, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { set(($0 / 5).rounded() * 5) }), in: range)
                .controlSize(.small)
            Text("\(Int(value))%")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }
}

/// 0–100% split into the red, yellow and green zones.
private struct ThresholdBar: View {
    let colors: ChargeColors

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            HStack(spacing: 2) {
                Capsule().fill(ChargeLevel.low.color).frame(width: max(4, w * colors.redBelow / 100 - 1))
                Capsule().fill(ChargeLevel.medium.color)
                    .frame(width: max(4, w * (colors.greenAbove - colors.redBelow) / 100 - 2))
                Capsule().fill(ChargeLevel.high.color)
            }
        }
        .animation(.smooth(duration: 0.25), value: colors)
    }
}
