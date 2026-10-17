# Standards: PowerScope (macOS)

Checked 2026-10-16. Recheck when a new framework is added, or after 90 days (next: 2027-01-14).

## Toolchain

| Item | In use | Current official | Source | Checked |
|---|---|---|---|---|
| Xcode | 27.0 (27A266a), local | **27.1 (27A9275), released 2026-10-15**; 27.2 beta 3 (27B5038j) | [Apple Developer Releases](https://developer.apple.com/news/releases/) | 2026-10-16 |
| Swift compiler | 6.4 (`swift --version`: swiftlang-6.4.0.34.1) | 6.4 in Xcode 27 / 27.1 | [Xcode system requirements](https://developer.apple.com/xcode/system-requirements/) | 2026-10-16 |
| Swift language mode | **Swift 5** (`SWIFT_VERSION 5.0`) | Swift 6 available | [Xcode system requirements](https://developer.apple.com/xcode/system-requirements/) | 2026-10-16 |
| macOS SDK | 27.0 (`xcrun --show-sdk-version`) | macOS 27 SDK in Xcode 27 / 27.1 | [Xcode system requirements](https://developer.apple.com/xcode/system-requirements/) | 2026-10-16 |
| Deployment target | macOS 14.0 | Xcode 27 deploys to macOS 12–27 | [Xcode system requirements](https://developer.apple.com/xcode/system-requirements/) | 2026-10-16 |
| Test machine OS | macOS 27.0.1 (26A434) | 27.0.1 is the current release; 27.2 beta 4 in testing | [Apple Developer Releases](https://developer.apple.com/news/releases/) | 2026-10-16 |
| iOS SDK / deployment target | iOS 27.0 SDK; iPhone app targets iOS 17.0 | Xcode 27 ships the iOS 27 SDK | [Xcode system requirements](https://developer.apple.com/xcode/system-requirements/) | 2026-10-17 |
| Test iPhone | iPhone 16 Pro (iPhone17,1), connected by cable | n/a | `xcrun devicectl list devices` | 2026-10-17 |
| Project generator | XcodeGen 2.46.0 (local) | 2.46.0 is the latest release | [XcodeGen releases](https://github.com/yonaskolb/XcodeGen/releases) | 2026-10-16 |
| Metal Toolchain | **Not installed, and not needed** | A separate Xcode component since Xcode 26 (`xcodebuild -downloadComponent metalToolchain`) | [Downloading and installing additional Xcode components](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components) | 2026-10-16 |

**Deviations to note**
- **Metal Toolchain is a separate download now.** The brief asked for a Metal `.distortionEffect` shader, but this Xcode has no Metal compiler until you download the component. Compiling the shader at runtime and handing it to SwiftUI crashed (`validateMTLFunctionType` assertion). By your choice, the genie uses NetPulse's technique instead: snapshot the card, slice it into strips, animate with Core Animation keyframes. The project has no `.metal` files and builds on a stock Xcode.
- **Swift 5 language mode**, matching NetPulse and SensorScope. IOKit's C callbacks and the event monitors hop to the main actor with `MainActor.assumeIsolated`. Moving to Swift 6 mode would mean auditing those.
- **Sign to Run Locally** (`CODE_SIGN_IDENTITY "-"`, no team). Builds on any Mac with no Apple ID set up. Your PROJECT-RULES default (team `HUYKA6BQUX`, automatic signing) is written for iOS device installs; a local menu bar app doesn't need it.
- Xcode 27.1 is out. Update when convenient; nothing here depends on it.

## Frameworks and APIs

| Framework / API | Used for | Reference | Notes |
|---|---|---|---|
| IOKit `IOPowerSources.h`: `IOPSCopyPowerSourcesInfo`, `IOPSCopyPowerSourcesList`, `IOPSGetPowerSourceDescription`, `IOPSNotificationCreateRunLoopSource`, `IOPSCopyExternalPowerAdapterDetails` | Charge %, charging, AC/battery, time estimates, adapter watts and current; plug/unplug notification | [IOPowerSources.h](https://developer.apple.com/documentation/iokit/iopowersources_h); local SDK header `IOKit.framework/Headers/ps/IOPowerSources.h` | Public and current. Checked against the macOS 27.0 SDK header. |
| IOKit `IOPSKeys.h` | Key names | Local SDK header `IOKit.framework/Headers/ps/IOPSKeys.h` | **Public adapter keys are only** `Watts`, `Current`, `AdapterID`, `AdapterRevision`, `SerialNumber`, `FamilyCode`, `Source`. `AdapterVoltage`, `Name`, `Manufacturer` and `IsWireless` come back from the public call but are **undocumented**. |
| IOKit IORegistry (`IOServiceGetMatchingServices`, `IORegistryEntryCreateCFProperties`) on `AppleSmartBattery`, `AppleSmartBatteryPack`, `IOPortFeaturePowerSource`, `IOPortFeaturePowerIn` | Live watts, temperature, health, cycles, active port | No public documentation; read from this Mac with `ioreg` (see README) | **Undocumented, and already changing:** macOS 27 moved `Temperature`, `DesignCapacity` and `AppleRawMaxCapacity` off `AppleSmartBattery` into `AppleSmartBatteryPack → BatteryData`. All of it lives in `PowerReader.swift`. |
| AppleSMC user client (`IOServiceOpen` + `IOConnectCallStructMethod`, selector 2) | Live watts: `PDTR` (incoming), `SBAP` (battery) | No public documentation. Key names and types read from this Mac (`#KEY` enumeration, 1,847 keys) | **Undocumented.** Updates about once a second; no privileges needed to read. The 80-byte parameter struct needs explicit padding in Swift (Swift packs nested structs tighter than C). `PDTR` verified equal to the registry's `SystemPowerIn` at three refreshes; `SBAP`'s sign is checked at run time. Lives in `PowerReader.swift`. |
| SMC per-port keys `D{n}JV` / `D{n}JI` | Live power the Mac sends to a device | Read from this Mac (SMC `#KEY` enumeration; `D1…`–`D3…` families) | **Undocumented.** Float volts and amps, about once a second. `D2` tracked an iPhone on USB-C port 2 within 0.1 W of `PowerOutDetails`; the charging port reads 0. |
| IOKit `IOServiceAddMatchingNotification` (`kIOFirstPublishNotification`, `kIOTerminatedNotification`) on `IOPortTransportComponentCCUSBPD`, `IOPortTransportStateUSB`, `IOPortFeaturePowerSource`, `IOUSBHostDevice` | Reacting the moment something is plugged in or pulled out | [IOServiceAddMatchingNotification](https://developer.apple.com/documentation/iokit/1514362-ioserviceaddmatchingnotification) | Public API. The class names are undocumented: they're the entries this Mac creates and removes per connection (the ports' `CC` entries are permanent, so they're excluded). Each callback must drain its iterator. |
| UIKit `UIDevice` battery (`batteryLevel`, `batteryState`, `batteryStateDidChangeNotification`) | iPhone app: level, charging state, instant plug/unplug | [UIDevice batteryState](https://developer.apple.com/documentation/uikit/uidevice/batterystate) | Public. Not re-verified this iteration beyond the device test. |
| IOPowerSources on iOS (`IOPSCopyPowerSourcesInfo`, `IOPSCopyExternalPowerAdapterDetails`) | iPhone app: whole-percent level, time estimates, charger W/V/A, wireless | Exported by IOKit on iOS (`IOKit.tbd`); no header in the iOS SDK | **Undocumented on iOS.** Verified on the device with a probe app. Fine for a personal install; App Review may reject private API use. |
| iOS sandbox vs IORegistry / SMC | — | Probe on iPhone 16 Pro, iOS 27 | `AppleSmartBattery` exposes only `ExternalConnected` (2 keys); pack, port and SMC entries return nothing; `IOServiceOpen` is denied (0xe00002c1). So no live watts, temperature, health or cycles on iPhone. |
| `xcrun devicectl` (install, launch, `capture screenshot`, `copy from`) | Installing on and screenshotting the iPhone | `xcrun devicectl help` (Xcode 27) | Local tool, verified by use. |
| ServiceManagement `SMAppService.mainApp` | Launch at login | [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) | macOS 13+. `register()` / `unregister()`, `status` (`requiresApproval` → `openSystemSettingsLoginItems()`). |
| AppKit `NSStatusItem` + `NSPanel` (`.nonactivatingPanel`) | Menu bar glyph (non-template `NSImage`), pop-out card | [NSStatusItem](https://developer.apple.com/documentation/appkit/nsstatusitem) | Doc link; not re-verified this iteration. |
| SwiftUI `MenuBarExtra` | **Not used, on purpose** | [MenuBarExtra](https://developer.apple.com/documentation/swiftui/menubarextra) | macOS 13+. The brief ruled it out because its label is rendered as a template; `NSStatusItem` keeps the glyph's color. |
| AppKit `NSVisualEffectView` (`.popover`, `.behindWindow`) | Card vibrancy | [NSVisualEffectView](https://developer.apple.com/documentation/appkit/nsvisualeffectview) | Doc link; not re-verified this iteration. Vibrancy can't be snapshotted, so the genie uses an opaque rendering of the card. |
| Core Animation (`CAKeyframeAnimation`, `CASpringAnimation`) | Genie and spring animations | [Core Animation](https://developer.apple.com/documentation/quartzcore) | Doc link; not re-verified this iteration. Same approach as NetPulse. |
| SwiftUI (`Canvas`, `TimelineView`, `contentTransition`, `onGeometryChange`) | Card UI, flow dots, sparkline | [SwiftUI](https://developer.apple.com/documentation/swiftui), [ContentTransition](https://developer.apple.com/documentation/swiftui/contenttransition) | All available on macOS 14. **Measured 2026-10-16:** `.numericText` moves every rolled digit about 1 px past its resting place and back, whatever the animation curve. Numbers use our own `RollingText` instead (same roll, plain ease, lands exactly). A `Canvas` clips anything drawn past its bounds, so glows need a margin (`.padding(-margin)`). |

## External services

None. No network calls, no analytics, no third-party packages.
