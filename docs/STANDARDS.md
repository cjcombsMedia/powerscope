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
| ServiceManagement `SMAppService.mainApp` | Launch at login | [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) | macOS 13+. `register()` / `unregister()`, `status` (`requiresApproval` → `openSystemSettingsLoginItems()`). |
| AppKit `NSStatusItem` + `NSPanel` (`.nonactivatingPanel`) | Menu bar glyph (non-template `NSImage`), pop-out card | [NSStatusItem](https://developer.apple.com/documentation/appkit/nsstatusitem) | Doc link; not re-verified this iteration. |
| SwiftUI `MenuBarExtra` | **Not used, on purpose** | [MenuBarExtra](https://developer.apple.com/documentation/swiftui/menubarextra) | macOS 13+. The brief ruled it out because its label is rendered as a template; `NSStatusItem` keeps the glyph's color. |
| AppKit `NSVisualEffectView` (`.popover`, `.behindWindow`) | Card vibrancy | [NSVisualEffectView](https://developer.apple.com/documentation/appkit/nsvisualeffectview) | Doc link; not re-verified this iteration. Vibrancy can't be snapshotted, so the genie uses an opaque rendering of the card. |
| Core Animation (`CAKeyframeAnimation`, `CASpringAnimation`) | Genie and spring animations | [Core Animation](https://developer.apple.com/documentation/quartzcore) | Doc link; not re-verified this iteration. Same approach as NetPulse. |
| SwiftUI (`Canvas`, `TimelineView`, `contentTransition`, `onGeometryChange`) | Card UI, flow dots, sparkline | [SwiftUI](https://developer.apple.com/documentation/swiftui), [ContentTransition](https://developer.apple.com/documentation/swiftui/contenttransition) | All available on macOS 14. **Measured 2026-10-16:** `.numericText` moves every rolled digit about 1 px past its resting place and back, whatever the animation curve. Numbers use our own `RollingText` instead (same roll, plain ease, lands exactly). A `Canvas` clips anything drawn past its bounds, so glows need a margin (`.padding(-margin)`). |

## Android toolchain (android/)

Checked 2026-10-17. The Android app is a separate Gradle project in `android/`, built with Android Studio's SDK and JDK.

| Item | In use | Current official | Source | Checked |
|---|---|---|---|---|
| Android Studio | 2026.2.1 (AI-262.9437.185), local | Current stable channel | [Android Studio](https://developer.android.com/studio) | 2026-10-17 |
| Android Gradle Plugin | **9.4.1** | 9.4.0 released September 2026; 9.4.1 is the newest non-preview build in Google's Maven index. Needs Gradle ≥ 9.6, JDK ≥ 17, Build Tools ≥ 36.0.0, supports API ≤ 37 | [AGP 9.4.0 release notes](https://developer.android.com/build/releases/agp-9-4-0-release-notes), [Maven index](https://dl.google.com/dl/android/maven2/com/android/tools/build/gradle/maven-metadata.xml) | 2026-10-17 |
| Gradle | 9.8.1 (wrapper) | 9.8.1 was already cached on this Mac by Android Studio; above AGP's 9.6 minimum | [Gradle releases](https://gradle.org/releases/) | 2026-10-17 |
| JDK | 25 (Android Studio's bundled JBR, `openjdk 25.0.3`) | AGP 9.x needs 17 or newer | [Java versions in Android builds](https://developer.android.com/build/jdks) | 2026-10-17 |
| Kotlin | **2.4.21** via AGP 9's built-in Kotlin; the Compose compiler plugin pins the version | 2.4.21 released 2026-10-08 (bug-fix release); 2.5.0 planned December 2026 | [Kotlin releases](https://kotlinlang.org/docs/releases.html), [What's new 2.4.20](https://kotlinlang.org/docs/whatsnew2420.html) | 2026-10-17 |
| Built-in Kotlin | On (AGP 9 default). `org.jetbrains.kotlin.android` is **not** applied; `kotlin { compilerOptions {} }` replaces `kotlinOptions` | Default since AGP 9.0; the opt-out flag `android.builtInKotlin` goes away in AGP 10 | [AGP 9.0 release notes](https://developer.android.com/build/releases/agp-9-0-0-release-notes), [Migrate to built-in Kotlin](https://developer.android.com/build/migrate-to-built-in-kotlin) | 2026-10-17 |
| Jetpack Compose BOM | **2026.09.00** → compose-ui 1.12.1, foundation 1.12.1, material3 1.4.0, material-icons 1.7.8 | Latest stable BOM. Compose 1.12 requires compileSdk 37 and AGP 9 | [Compose BOM](https://developer.android.com/develop/ui/compose/bom), [BOM mapping](https://developer.android.com/develop/ui/compose/bom/bom-mapping), [Compose setup](https://developer.android.com/develop/ui/compose/setup-compose-dependencies-and-compiler) | 2026-10-17 |
| activity-compose | 1.13.0 | Not in the BOM; 1.13.0 is the newest stable in Google's Maven index | [Compose setup](https://developer.android.com/develop/ui/compose/setup-compose-dependencies-and-compiler) | 2026-10-17 |
| compileSdk / targetSdk / minSdk | 37 / 36 / 28 | Android 17 is API 37 ("Cinnamon Bun"), needs AGP ≥ 9.1.1. targetSdk stays at 36, the test phone's level, until Android 17 behavior changes are reviewed. minSdk 28 for `computeChargeTimeRemaining()` | [Set up the Android 17 SDK](https://developer.android.com/about/versions/17/setup-sdk) | 2026-10-17 |
| SDK platform / Build Tools | android-37.0 / 36.0.0, both already installed | Match AGP 9.4's defaults | SDK Manager | 2026-10-17 |
| Test phone | Samsung Galaxy A37 (SM-A376U1), Android 16, API 36, 1080×2340 at 450 dpi (384 dp wide) | | `adb shell getprop` | 2026-10-17 |

### Android battery APIs

| API | Used for | Reference | Notes |
|---|---|---|---|
| Sticky `ACTION_BATTERY_CHANGED` extras: `EXTRA_LEVEL`/`EXTRA_SCALE`, `EXTRA_STATUS`, `EXTRA_PLUGGED`, `EXTRA_VOLTAGE` (mV), `EXTRA_TEMPERATURE` (tenths °C), `EXTRA_HEALTH`, `EXTRA_TECHNOLOGY`, `EXTRA_PRESENT` | Charge, state, plug type, voltage, temperature, health label | [BatteryManager](https://developer.android.com/reference/android/os/BatteryManager); API levels read from the installed SDK's `api-versions.xml` | Public since API 5. Android refreshes these on change, not on a clock. |
| `EXTRA_CYCLE_COUNT`, `EXTRA_CHARGING_STATUS` (API 34) | Cycle count; adaptive / long-life charging policy | same | Public. The Galaxy A37 reports `cycle_count: 0` and `charging_status: 0`, so both show as "not reported". The policy values (`CHARGING_POLICY_*`) are hidden constants; the app treats 1 as plain charging and 2–4 as holding. |
| `BatteryManager.getIntProperty(BATTERY_PROPERTY_CURRENT_NOW / CURRENT_AVERAGE)` (µA), `getLongProperty(BATTERY_PROPERTY_CHARGE_COUNTER)` (µAh), `computeChargeTimeRemaining()` (API 28) | Live battery watts (V × I), remaining mAh, estimated full capacity, time to full | same | Public since API 21 / 28. `Int.MIN_VALUE` / `Long.MIN_VALUE` mean unsupported. Android documents positive current as charging but some phones invert it; the app learns the sign while on battery, when the current can only be flowing out. |
| Intent extras `max_charging_current`, `max_charging_voltage` (µA, µV) | Negotiated charger power | Not public; present in the battery service's sticky intent on many phones | **Undocumented.** The Galaxy A37 sends 0 for both, so the Charger tile says "Not available on this phone". |
| `PowerManager.currentThermalStatus` (API 29), `PowerManager.isPowerSaveMode` | Phone tile: thermal state in a word, battery saver on/off | [PowerManager](https://developer.android.com/reference/android/os/PowerManager) | Public. Thermal status 0–6 (none → shutdown). Read with each 1 s sample. Checked 2026-10-17. |
| `com.android.internal.os.PowerProfile.getBatteryCapacity()` via reflection | Design capacity shown beside the estimated full charge | Not public; Android's own battery statistics use it | **Undocumented / internal.** Readable on the Galaxy A37 (4905 mAh). Wrapped in `runCatching`; when it fails, the health strip just omits the design figure. Not used for a health percentage: the fuel gauge's full-charge counter (4500 mAh) and the profile figure disagree by 8% on a day-old battery. |
| Samsung extras in the battery broadcast: `hv_charger`, `protection`, `power_sharing` (also seen: `charge_type`, `charger_type`, `online`, `misc_event`, `current_event`, `pogo_plugged`) | Fast-charger note, battery-protection note, wireless power-sharing note | Dumped from the sticky intent on the Galaxy A37 (28 extras; logged once per launch under tag `PowerScope`) | **Undocumented, Samsung-only.** Each is read only if the key is present, so other phones show nothing. Meanings inferred from Samsung's own `dumpsys battery` output on this phone. |
| Not available to apps: charger wattage, system power draw, which port, devices being charged, health percentage, `/sys/class/power_supply`, `dumpsys batterystats` (signature permission) | The Mac card's Incoming and System tiles, port badge, accessory rows, health % | Checked on the Galaxy A37: `/sys/class/power_supply` is permission-denied even to the shell user | These tiles say "Not available on this phone" rather than showing zero. |

## External services

None. No network calls, no analytics, no third-party packages.
