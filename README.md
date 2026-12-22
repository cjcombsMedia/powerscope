# CJ's PowerScope

The app is called **CJ's PowerScope** wherever people see it (Finder, the home screen, the launcher,
the card's header and menus). The repo, bundle IDs, the Android package and the process name keep
the short name, PowerScope, so nothing stored or trusted under those is lost.

Power-flow monitors with one design, built natively for each platform:

- **macOS** (this folder): a menu bar app, Swift + AppKit + SwiftUI. Described below.
- **Android** ([`android/`](android/)): the same card as a phone app, Kotlin + Jetpack Compose. See [Android](#android).
- **Windows** ([`windows/`](windows/)): the same card from the notification area, C# + WinUI 3 + Win2D. See [Windows](#windows).
- **iPhone** ([`PowerScopeiOS/`](PowerScopeiOS/)): see *iPhone app*.

## macOS

A macOS 14+ menu bar app that shows power flowing into and out of a MacBook. The menu bar battery
fills green, yellow or red with the charge, with a bolt while charging and a plug when it's plugged
in but not charging. Click it and a card pours out of the icon, genie style, showing:

- a charge gauge
- an animated Adapter → Mac → Battery flow (dot speed and line weight follow the watts, and the
  battery link runs backwards while the battery is supplying power)
- tiles for incoming, system, battery and charger watts, plus time to full or time left
- which port is charging and from what
- battery health, cycles and temperature
- a five-minute sparkline
- the three to five apps using the most energy (or battery, when unplugged), from the kernel's
  per-process energy billing, measured only while the card is open, with the time until the battery
  is under 5% at the current draw and how many minutes closing each app would give back. The
  estimate follows the live sensors, so it moves within seconds of an app opening or closing

No Dock icon, no sandbox, no network calls, no analytics, no third-party code.

## Name and icon

People see **CJ's PowerScope**; the code, bundle IDs and process keep **PowerScope**. The icon is
CJ's standard: a black gradient tile, the charge ring in white outline and a yellow bolt. All of it
is drawn by one script, which writes the Icon Composer document for Mac and iPhone, the Android
adaptive icon (with a themed layer) and the numbers for the small in-app icon:

```bash
python3 -I tools/make-icon.py
```

## Install on a Mac

See [INSTALL.md](INSTALL.md). The short version, in the repo folder:

```bash
./install-mac.sh          # build what's checked out and install to /Applications
./install-mac.sh --pull   # pull the latest main first
```

Paste this to Claude Code on another Mac:

> Pull github.com/cjcombsMedia/powerscope and follow INSTALL.md to install PowerScope for Mac.

## Build and run

Open `PowerScope.xcodeproj` and press Run, or:

```bash
./build.sh            # Release build into build/PowerScope.app (installs as "CJ's PowerScope.app")
./build.sh --install  # also copies it to /Applications and launches it
```

It's signed to run locally (ad hoc, no team), so it builds on any Mac with Xcode 27 and nothing else
set up. It doesn't need the Metal Toolchain (see *The genie* below). `project.yml` is the XcodeGen
spec; run `xcodegen generate` if you add files.

## iPhone app

`PowerScopeiOS` is the same idea for the iPhone itself, in the same style: the gauge, a Charger →
iPhone flow, and tiles for the charger (rated W, V × A), wired or wireless, time to full or
remaining, Low Power Mode and heat. It also has a chart of charge over the session and a measured
charge rate in %/hr. It updates the moment you plug in or unplug (UIDevice notifications, which
take precedence over the slower IOPowerSources snapshot so the title, ring spark and flow dots
switch together) and every 2 s while it's open. It records only while it's open.

iOS shows apps much less than macOS. A probe app on an iPhone 16 Pro (iOS 27) found:

| Data | iPhone |
|---|---|
| Battery %, charging / full / on battery, time to full and empty | Available: `UIDevice`, plus IOPowerSources' battery dictionary (exported by IOKit on iOS, header not in the SDK, so `PowerScopeiOS/PowerSources.h` declares it) |
| Charger watts, voltage, current, wired or wireless, USB-PD voltages | Available: `IOPSCopyExternalPowerAdapterDetails` (`Watts`, `AdapterVoltage`, `Current`, `IsWireless`, `UsbHvcMenu`) |
| Low Power Mode, thermal state | Available: `ProcessInfo` |
| Input current limit iOS set for the charger (`PMUConfiguration`), raw plug state | Available, undocumented; shown as "limit N A" when it's below the charger's current |
| Live watts, voltage, current, temperature, health, cycle count | **Not available**: the battery's IORegistry entry shows apps only `ExternalConnected`, and the SMC can't be opened. The iPhone card leaves these out (one footnote points at Settings › Battery) rather than showing empty tiles. |

The shared files (`PowerSnapshot`, `Format`, `Palette`, `RollingText`, `BatteryGauge`, `Tiles`) are
compiled into both apps. The iPhone app is signed with team `HUYKA6BQUX` and installs to a connected
phone:

```bash
xcodebuild -project PowerScope.xcodeproj -scheme PowerScopeiOS -destination 'id=<iPhone UDID>' -allowProvisioningUpdates build
xcrun devicectl device install app --device <iPhone UDID> build/…/Debug-iphoneos/PowerScope.app
```

## Using it

- **Click** the battery: open or close the card. **Shift-click**: slow-motion genie.
- **Escape** or a click anywhere else closes it.
- The menu bar percentage is drawn into the battery image (not the button's title), so it lines
  up with the battery on 1x monitors as well as Retina.
- **LIVE** in the card's header pulses each time a reading arrives (every 2 s by default). On a Mac
  without the live power sensors it says how old the data is instead ("Updated 42 s ago").
- **Power use.** With the card closed, PowerScope reads every 10 s (60 s when the Mac is hot or in
  Low Power Mode), which is all the menu bar's percentage and icon need; plugging or unplugging
  still updates it at once. The card reads at the interval set in Settings while it's open. When
  the screens go off, another user switches in, or the Mac goes to sleep, everything stops (timers,
  notifications, the SMC connection) and the card closes. After wake it waits a random 1–5 s, then
  reads fresh. It never holds a power assertion or turns off App Nap. Each pause and resume is
  logged: `log show --last 15m --predicate 'subsystem == "com.cjcombs.powerscope"'`.
- **Gear** on the card, or **right-click** the battery: settings. Settings cover the refresh
  interval (1–10 s), the green and red thresholds, the percentage in the menu bar, Genie or Spring
  animation, and launch at login (via `SMAppService`; approve in System Settings › Login Items if
  macOS asks).

Debug builds also accept `--debug-render <dir>`, which writes card snapshots for several power
states (MagSafe charging, weak USB-C, on battery, charge on hold, an Intel-style reading, settings),
the menu bar glyphs, and genie and spring frames as PNGs. `--open` pops the card at launch.

## Where every number comes from

All IOKit access is in [`PowerScope/Power/PowerReader.swift`](PowerScope/Power/PowerReader.swift).
Each value is looked up in several places, in order, and left empty when none has it. The card
then says **"Not available on this Mac"** instead of showing zero. If a future macOS renames
something, that file is the only one to change.

### Public API (IOPowerSources, documented in `IOPSKeys.h`)

| Shown as | Key |
|---|---|
| Charge % | `Current Capacity` / `Max Capacity` |
| Charging, plugged in | `Is Charging`, `Is Charged`, `Power Source State` = `AC Power` |
| Time to full / time left | `Time to Full Charge`, `Time to Empty` (minutes) |
| Charger rating, current | `IOPSCopyExternalPowerAdapterDetails()` → `Watts`, `Current` |
| Plug / unplug / state changes | `IOPSNotificationCreateRunLoopSource` (then a poll for live telemetry: 2 s with the card open, 10 s for the menu bar) |

### Live watts (SMC, undocumented)

macOS refreshes the battery's IORegistry entry **once a minute** (its `UpdateTime` advanced exactly
every 60 s on this Mac), so watts read from there can sit unchanged for a long time. The SMC's power
sensors update about once a second, and reading them needs no admin rights. When they're there,
the watts come from them:

| Shown as | SMC key | Notes |
|---|---|---|
| Incoming W | `PDTR` (float, W) | Matched the registry's `SystemPowerIn` exactly at every registry refresh |
| Battery W | `SBAP` (float, W) | The sign convention isn't documented, so PowerScope checks it: on battery the battery must be discharging, and at each registry refresh `SBAP` must agree with the registry's `BatteryPower` in sign and roughly in size. Otherwise the registry value is used. |
| System W | incoming − battery | The registry's own definition, so the flow always adds up. (`PSTR`, "system total", ran about 2 W different from the registry's `SystemLoad`, so it isn't used.) |
| Device the Mac is powering | `D{n}JV` × `D{n}JI` (float V × A) for port index *n* | Index *n* is the same index `PowerOutDetails` reports as `PortIndex`, and matched USB-C port *n* here. The charging port reads 0. Matched `PowerOutDetails` within 0.1 W. |

### Plugging something in

The battery entry's `PowerOutDetails` (the only other source for a device's power) refreshes once a
minute, which is why a phone used to take up to a minute to appear. Now:

- **Instantly:** IOKit notifies PowerScope when a port's USB-PD link, USB data connection, power
  source or USB device appears or disappears (`IOServiceAddMatchingNotification`). It reads at once,
  then 8 more times in the next 4 s while the device negotiates.
- **Which ports are devices:** a connected USB-C port (`AppleHPMInterface` `ConnectionActive`) whose
  partner offers no power (no `IOPortFeaturePowerSource` under it), and isn't the charging port. A
  row appears as soon as there's USB data (`IOAccessoryUSBConnectString` = `Device`) or power, reading
  "Connecting…" until watts flow, and stays until the cable is pulled.
- **What it is:** the name of the USB device plugged straight into that port (`USB Product Name`,
  traced to the port through its parent's `UsbIOPort`). The port's own `SOPMfgString` is left alone:
  it keeps the previous partner's name after a different device is connected.

Measured on this Mac with an iPhone: the row appeared the moment the cable connected, watts followed
about 1.5 s later (USB-PD negotiation), the name about 2 s later, and unplugging removed the row
at once. It used to take up to 60 s.

### Undocumented (IORegistry, read from this Mac with `ioreg`)

| Shown as | Where | Notes |
|---|---|---|
| Incoming W (fallback) | `AppleSmartBattery → PowerTelemetryData → SystemPowerIn` (mW); else `SystemVoltageIn × SystemCurrentIn` | Apple silicon only. Refreshes once a minute. |
| System W (fallback) | `PowerTelemetryData → SystemLoad` (mW); else incoming − battery | Apple silicon only |
| Battery W (fallback; + in / − out) | `PowerTelemetryData → BatteryPower` (signed mW); else `Voltage × Amperage` (mV × mA) | Signed values are 64-bit two's complement: `ioreg` prints −3163 mA as 18446744073709548453 |
| Data age | `UpdateTime` (Unix seconds) | Shown in the header when the live sensors aren't available |
| Accessory output (USB-C out) | `PowerOutDetails[] → Watts` (mW, despite the name), `PortIndex` | Apple silicon only |
| Charger voltage, name | `AdapterVoltage`, `Name` / `Manufacturer` in the adapter dictionary | Returned by the public call, but not in `IOPSKeys.h`. Non-Apple bricks often have no name. |
| Active port | `IOPortFeaturePowerSource` with a `WinningPowerSourceOption`: `ParentPortTypeDescription` (`USB-C`, `MagSafe 3`), `ParentPortNumber`, plus that option's `Voltage (mV)`, `Max Current (mA)`, `Max Power (mW)` | Fallback: `BestAdapterIndex` into `PortControllerInfo` (index only) |
| Cycles | `CycleCount`, rated `DesignCycleCount9C` | |
| Health | full-charge mAh ÷ design mAh: `AppleRawMaxCapacity` or `BatteryData → FullChargeCapacity`, over `DesignCapacity` | On Apple silicon `MaxCapacity` is a percentage (100), so it can't be used for health. Shown capped at 100%. |
| Temperature | `Temperature` (0.01 °C), then `VirtualTemperature` | |
| Charge on hold | `ChargerData → NotChargingReason` ≠ 0 | |
| Charge limit (shield, ring mark, "Limit 80%") | `/Library/Preferences/com.apple.powerd.charging.plist` → `policies`: `manualChargeLimit` is the limit from System Settings, `optimizedBatteryCharging` is a temporary hold. The lowest one is in force. | A file, not the IORegistry. Decoded again only when its date changes. `pmset -g battlimit` prints the same list, but the call behind it needs a private Apple entitlement. Checked on macOS 27.3 only; if the file is missing or changes shape, no limit is shown. |

**macOS 27 moved things.** On this Mac (MacBook Air 15" M3, macOS 27.0.1), `Temperature`,
`DesignCapacity`, `AppleRawMaxCapacity` and `NominalChargeCapacity` are no longer top-level keys on
`AppleSmartBattery`. They're under the child `AppleSmartBatteryPack → BatteryData`, so the reader
checks the top level, then `BatteryData`, then the pack.

**Finding the charging port.** `ConnectionActive` is true for any connected device, data included,
and `IOPortFeaturePowerIn`'s `Active` flag read *No* on the port that was actually charging. The
reliable signal is the `IOPortFeaturePowerSource` child of a port's *Power In* feature that has a
`WinningPowerSourceOption`; `ioreg` also marks it `[*]`. macOS gives the port's type and number
(`Port-USB-C@1`) but not where on the case it is. So for USB-C the card shows the number and says
so. MagSafe needs no caveat, because there's only one MagSafe port.

**"Draining on Adapter."** When the adapter supplies less than the Mac uses (a 5 V phone brick, or
a heavy load on a small charger), macOS can still report `IsCharging = Yes` while the battery loses
watts. PowerScope goes by the measured battery watts, so it shows the battery assisting, with the
plug glyph rather than the bolt.

### Intel Macs

Expected behavior from the keys Intel Macs publish. **Not tested on an Intel Mac.**

| Data | Intel |
|---|---|
| Charge %, charging, time estimates, charger watts | Available (public API) |
| Battery W | Available (`Voltage × Amperage`) |
| Health, cycles, temperature | Available (`MaxCapacity` is mAh on Intel, top-level `Temperature` and `DesignCapacity`) |
| Incoming W, system W while plugged in | **Not available**: there's no `PowerTelemetryData`. On battery, system W = battery discharge. |
| Live once-a-second watts | **Not expected**: Intel SMCs use different power keys. The header shows the data's age instead. |
| Which port is charging | **Not available**: no `IOPortFeaturePowerSource` entries |
| Accessory output, rated cycle count | **Not available** |

### Desktop Macs (no battery)

On a Mac mini, Mac Studio, iMac or Mac Pro the card swaps the battery for what a desktop can tell
you. It switches on its own: when the first reading finds no battery, the desktop card and menu bar
icon take over. Checked on a Mac mini (M6), macOS 27.2.

| Shown | Source | Notes |
|---|---|---|
| Watts (dial, Power tile, menu bar "17 W") | SMC `PDTR`, falling back to `PSTR` | The whole Mac, after its built-in power supply. Both keys read the same watts (`PSTR` lags a second) and rose 12 W with six busy cores. The wall outlet sees a little more, by the supply's losses. |
| Apps slice, energy impact by app | `proc_pid_rusage` `ri_energy_nj`, the kernel's per-process energy billing | Same source as the laptop's app list. Only processes PowerScope can read, so system daemons fall into "Rest of Mac". Each row's share is of the whole Mac's watts; hover for CPU % and idle wakeups per second. Not Activity Monitor's Energy Impact score, which Apple doesn't publish; this is measured watts. |
| GPU slice and tile | IOReport `Energy Model` group, `GPU Energy` channel (nJ) | Private framework, the one `powermetrics` reads, loaded with `dlopen`/`dlsym`. On this chip the group has no CPU channel, so the CPU share comes from the per-app billing. |
| Devices slice and rows | SMC `D{n}JV` × `D{n}JI` per USB-C port | Same as on a laptop. A hub or drive shows up with its draw. |
| Rest of Mac | Whole Mac minus the measured slices | Memory, storage, the fan, the ports, system processes and supply losses. If the measured slices briefly overshoot the total (they refresh at different moments), they're scaled to fit. |
| Cost a month | Time-weighted average watts over the last five minutes × 24 h × your price | A what-if for running like this around the clock. Price in Settings; starts at $0.18/kWh, the EIA's US residential average for January to May 2026. |
| CPU % | `host_processor_info` load ticks, all cores | Public Mach API. |
| Fan | SMC `FNum`, `F0Ac`, `F0Mn`, `F0Mx` | The SMC's long-standing fan keys. |
| Chip °C, SSD °C | HID event system temperature sensors named `PMU tdie…` (hottest of them) and `NAND CH0 temp` | Private, loaded with `dlsym`. Used instead of the SMC's `T…` keys because the HID sensors carry names and the SMC keys' meanings on this chip aren't documented. |
| Cool / Warm / Hot / Critical | `ProcessInfo.thermalState` | Public. |
| Model name | IORegistry `IODeviceTree:/product` → `product-name` | "Mac mini (M6)". |

The extra readings run only while the card is open. With the card closed the menu bar reads one SMC
key every 10 seconds, as on a laptop, and the IOReport subscription and the HID client are closed.

## The genie

The brief asked for a Metal `.distortionEffect` shader. Xcode 27 ships without the Metal compiler,
which is a separate download (`xcodebuild -downloadComponent metalToolchain`). Compiling the shader
at runtime crashed inside Metal. So, as in NetPulse, the genie uses no shader. The card is rendered
to an image, cut into ~1.5 pt strips, and each strip follows precomputed Core Animation keyframes:
the sides bend into a funnel toward the icon while the content slides through it. It runs in the
render server with no per-frame app work. The **Spring** setting is the fallback: a scale from 10%
anchored at the icon, with a fade.

The live card uses real behind-window vibrancy (`NSVisualEffectView`). Vibrancy can't be captured
in a snapshot, so the genie frames use an opaque rendering of the same card, swapped for the live
one when it lands.

## Layout

```
PowerScope/
  App/App.swift                     entry point, status item wiring, right-click menu
  Power/PowerReader.swift           all IOKit and IORegistry reads, with fallbacks
  Power/PowerSnapshot.swift         the reading model, derived state, health, °F
  Power/PowerMonitor.swift          IOPS notification + poll, smoothing, 5-minute history
  Power/PowerCoordinator.swift      every pause and resume: sleep, wake, screens, heat, Low Power Mode
  MenuBar/BatteryGlyph.swift        the non-template menu bar battery
  MenuBar/StatusItemController.swift
  Panel/PanelController.swift       panel placement, Escape / click-outside, vibrancy
  Panel/Genie.swift                 genie and spring animations (from NetPulse)
  Views/…                           card, gauge, flow, tiles, sparkline, settings
  Views/RollingText.swift           rolling digits that land without shifting
  Support/Settings.swift            settings + ChargeColors (the threshold config)
  Debug/DebugRender.swift           --debug-render (Debug builds only)
                                    (Debug builds also take --simulate-sleep: see PowerCoordinator)
PowerScopeiOS/                      the iPhone app: reader, monitor, screen, icon
docs/                               STORY, STANDARDS, VALUE_RECEIPT
screenshots/
```

## Android

[`android/`](android/) holds a separate Gradle project with the same card: gauge, Charger → Phone →
Battery flow, tiles, connection badge, health strip and five-minute history, plus a row of four
dials for what a phone measures directly (battery voltage, current, temperature, and Android's
thermal headroom). It is written from scratch in Kotlin and Jetpack Compose (no shared code with
the Mac app, by design), targets Android 9 and later, and needs no permissions. The card is designed
at the Mac card's 360 points and scaled to fill whatever screen it's on; the history chart
stretches to take up any slack.

```bash
cd android
./build.sh            # debug APK into app/build/outputs/apk/debug/
./build.sh --install  # also installs it on the connected phone over adb and launches it
```

The script uses Android Studio's bundled JDK and the SDK at `~/Library/Android/sdk` unless
`JAVA_HOME` / `ANDROID_HOME` say otherwise, and writes `local.properties` if it is missing. Or open
`android/` in Android Studio and press Run.

### Where every Android number comes from

All battery access is in [`PowerReader.kt`](android/app/src/main/java/com/cjcombs/powerscope/power/PowerReader.kt).

| Shown as | Source |
|---|---|
| Charge %, status, plug type, voltage, temperature, health label | Sticky `ACTION_BATTERY_CHANGED` extras |
| Battery watts (the only measured watts on Android) | `BATTERY_PROPERTY_CURRENT_NOW` × voltage, once a second |
| Remaining and estimated full mAh | `BATTERY_PROPERTY_CHARGE_COUNTER`, scaled by the charge % |
| Time to full | `BatteryManager.computeChargeTimeRemaining()` |
| Time left | Charge counter ÷ average current |
| Thermal state, battery saver, headroom dial | `PowerManager.currentThermalStatus`, `isPowerSaveMode`, `getThermalHeadroom(0)` |
| Design capacity (beside the estimated full charge) | `PowerProfile.getBatteryCapacity()` by reflection; internal, so it may be absent |
| Fast charger, battery protection, power sharing notes | Samsung's `hv_charger`, `protection`, `power_sharing` extras, only when present |
| Cycle count, charging policy | `EXTRA_CYCLE_COUNT`, `EXTRA_CHARGING_STATUS` (Android 14+; 0 means the phone doesn't report it) |
| Charger volts × amps | `max_charging_voltage` / `max_charging_current` intent extras (undocumented; 0 when not reported) |

Android gives apps no charger wattage, no system draw, no port identity and no list of devices
being charged, so those tiles say **"Not available on this phone"** rather than inventing a zero.

## Windows

[`windows/`](windows/) holds the Windows app: the Mac card ported number for number to C#, WinUI 3
(Windows App SDK 2.7) and Win2D, for Windows 11. A colored battery in the notification area (bolt while
charging, plug while plugged in and not charging, the percentage inside it if you like) pours the card
out of the icon with the same genie, or the spring. The card has the same sections, colors, rolling
digits, gauge spring, flow dots, LIVE pulse and settings; it sits on Windows' own Acrylic with the Mac's
20-point corners. Text is Segoe UI Variable (SF Pro can't ship on Windows) spaced like SF Pro, and
symbols are Segoe Fluent Icons or drawn to match the SF Symbols.

```powershell
.\install-windows.ps1          # build what's checked out, install for this user, start it
.\install-windows.ps1 -Pull    # pull main from TANSTAFL first
.\check.ps1                    # lint, build, test, and render every screen offscreen
```

`PowerScope.exe --debug-render <folder>` draws the card in six power states (light and dark), the
settings page, every tray icon at 100-200% scale, five genie frames and the app icon as PNG/ICO files,
with no window on screen. `--open` pops the card at launch. `--open --anchor x,y,w,h` (screen pixels)
opens it beside that rectangle instead of the tray icon: below it near the top of the screen, above it
near the bottom, beside it halfway down an edge. CJ's Tools' floating battery item uses this.

**Hiding Windows' battery icon.** Windows doesn't let an app replace its battery icon in place, but it
has a documented per-user setting that removes it: the policy "Remove the battery meter" (`HideSCAPower`).
Settings > Taskbar > **Hide the Windows battery icon** turns it on or off; Windows applies it when
Explorer restarts, which the **Restart Explorer now** link does. PowerScope's battery is then the only one.

**Power use.** With the card closed, the tray icon is event-driven (plug, unplug, battery % and status
notices) with a slow 10 s read for charge-state changes, and the process runs in Windows' EcoQoS
("Efficiency mode"). The card reads at the Settings interval while open, draws frames only while
something moves (45 per second for the flow dots, over a cached still layer), and stops everything when
the screens go off, the session locks or the PC sleeps; after wake it waits a random 1-5 s. Pauses and
resumes are logged to `%LOCALAPPDATA%\CJ's PowerScope\power.log`. Measured on the ROG Strix (16 threads):
with the card closed, 0.05% of one core and 62 MB; with it open, about 6% of one core (0.4% of the CPU).
`POWERSCOPE_PERF=1` logs how many frames of each kind the card drew every 10 s.

### Where every Windows number comes from

All reads are in [`windows/src/PowerScope.Core/Power/`](windows/src/PowerScope.Core/Power/).

| Shown as | Source |
|---|---|
| Charge %, plugged in, time left | `GetSystemPowerStatus` (what the Windows battery icon shows) |
| Battery W (+ in / - out), volts | `IOCTL_BATTERY_QUERY_STATUS` `Rate` (mW) and `Voltage` (mV), per battery |
| Health, capacities | `IOCTL_BATTERY_QUERY_INFORMATION`: full-charge / design capacity, in **mWh** (Windows' unit) |
| Cycles, temperature | The same IOCTL's `CycleCount` and `BatteryTemperature`, when the firmware reports them (this ROG doesn't) |
| System W on battery | The battery's discharge rate (the battery is the only supply) |
| CPU package W | `\Energy Meter(*_PKG)\Power` (RAPL through Windows' Energy Metering Interface) |
| Apps using the most energy | Each process's share of all CPU time (`NtQuerySystemInformation`), times the package watts; WebView2 and console hosts count for the app that started them |
| Time to full | (full - remaining) / charge rate |
| Adapter input W, charger rating, port, devices powered | **Not available**: Windows has no public API for them. The card says "Not available on this PC". |

## License

MIT. See [LICENSE](LICENSE): you can use, copy, change and share this code, including in commercial work,
as long as the copyright and license notice stay with it. It comes with no warranty.

The Gradle wrapper files under `android/` (`gradlew`, `gradlew.bat`, `gradle/wrapper/`) come from the Gradle
project and stay under their own Apache 2.0 license.
