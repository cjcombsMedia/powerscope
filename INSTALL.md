# Installing CJ's PowerScope

CJ's PowerScope is a menu bar power monitor for the Mac, with companion apps for iPhone and Android,
and the same card for Windows 11 from the notification area (see *Windows* below).
The repo, the bundle ID (`com.cjcombs.powerscope`) and the process name (`PowerScope`) keep the short
name; the app you see is called "CJ's PowerScope".
Everything builds from this repo; there are no prebuilt downloads.

Repos (both public): `cj/powerscope` on TANSTAFL (`tanstafl.devservers1313.space`, the source)
and `github.com/cjcombsMedia/powerscope` (the second copy). Anyone can clone either one over HTTPS
with no account. On CJ's own Macs the easiest way is CJ's MacTools → App Updater → CJ's PowerScope →
**Install** (or **Update**). It clones from TANSTAFL and runs the same script as below.

Any Mac can also use **CJ's App Updater**, the standalone updater for CJ's public apps: it finds
this repo on either server by its `cjapp.json` (and the `cj-app` topic on GitHub), clones it
anonymously and runs `install-mac.sh`. `cjapp.json` lists the Windows app too
(`"platform": "windows"`, `install-windows.ps1`); today's updaters are Mac-only and skip that entry.

## What you need

- **Mac app:** macOS 14 or later and Xcode 27 (the App Store build). Nothing else; the app is
  signed to run locally, so no Apple ID or team is needed.
- **iPhone app (optional):** an iPhone on iOS 17 or later connected by cable, and the signing team
  in `project.yml` (automatic signing).
- **Android app (optional):** Android Studio's SDK with `adb`, and a phone on Android 9 or later
  connected with USB debugging on.
- **Repo access:** none to clone and build; both repos are public. Pushing changes needs SSH access
  to TANSTAFL (`ssh://git@tanstafl.devservers1313.space:2222/cj/PowerScope.git`). The GitHub copy is
  a read-only archive.

## First install on a new Mac

Any Mac, no account needed:

```bash
git clone https://github.com/cjcombsMedia/powerscope.git ~/CLAUDE/Projects/powerscope
cd ~/CLAUDE/Projects/powerscope
./install-mac.sh
```

The same works from the source repo: `git clone https://tanstafl.devservers1313.space/cj/powerscope.git ~/CLAUDE/Projects/powerscope`.

CJ's own Macs, with push access over SSH:

```bash
git clone ssh://git@tanstafl.devservers1313.space:2222/cj/PowerScope.git ~/CLAUDE/Projects/powerscope
cd ~/CLAUDE/Projects/powerscope
./install-mac.sh
```

The script finds Xcode even when `xcode-select` points at the Command Line Tools, builds the
Release configuration, quits any running copy (by bundle ID), installs
`/Applications/CJ's PowerScope.app`, removes the old `/Applications/PowerScope.app` if it's still
there, launches the app and prints the commit it installed.

## Updating

In the repo folder:

```bash
./install-mac.sh --pull
```

`--pull` refuses to run over uncommitted changes, switches to `main`, runs
`git pull --ff-only origin main`, then builds and installs. Add `--ios` or `--android` to update a connected phone at the same time.

## Checking it worked

1. A colored battery appears in the menu bar (green, yellow or red by charge, with a bolt while
   charging or a plug when plugged in but not charging). On a Mac with no battery (Mac mini,
   Mac Studio, iMac, Mac Pro) it's a ring around a bolt with the Mac's watts, such as "17 W".
   If a menu bar manager hides new icons, look for it there.
2. Click it: the card pours out of the icon with the gauge, the Adapter → Mac → Battery flow,
   tiles, port, health, the five-minute chart and the apps using the most energy. On a desktop
   Mac the card shows where the watts go (apps, GPU, USB-C devices, the rest), what that draw
   would cost a month, CPU, GPU, fan, chip and SSD temperatures, and each app's energy impact.
3. Right-click the icon for Settings and **Launch at Login**. If it was on before the rename, turn
   it off and on once so macOS records the new location.
4. Idle check (optional): with the card closed, `top -l 2 -s 15 -stats pid,command,cpu,idlew -pid $(pgrep -x PowerScope) | tail -1`
   should show about 0.0% CPU and a handful of wakeups.

## Phones

- **iPhone:** `./install-mac.sh --ios` with the iPhone connected builds `PowerScopeiOS`, installs
  and launches it. Trust the developer profile on the phone the first time if iOS asks.
- **Android:** `./install-mac.sh --android` (or `android/build.sh --install`) builds the debug APK
  and installs it over `adb`.

## Windows

**What it needs:** Windows 11 (22H2 or later), x64 or Arm64; Git (`winget install Git.Git`); the
.NET 10 SDK (`winget install Microsoft.DotNet.SDK.10`). The repo is public, so no account or SSH key is needed.
No Visual Studio and no administrator rights: the Windows App SDK and .NET runtime go inside the app folder.

First install (any folder works; `-o tanstafl` names the remote the way `-Pull` expects):

```powershell
git clone -o tanstafl https://tanstafl.devservers1313.space/cj/powerscope.git "D:\CLAUDE PROJECTS\Power-Scope"
```

CJ's own PCs, with push access over SSH: `git clone -o tanstafl git@forgejo-tanstafl:cj/PowerScope.git "D:\CLAUDE PROJECTS\Power-Scope"`.

```powershell
cd "D:\CLAUDE PROJECTS\Power-Scope"; .\install-windows.ps1
```

The script builds a Release copy, quits a running copy (`PowerScope.exe --quit`), installs to
`%LOCALAPPDATA%\Programs\CJ's PowerScope`, adds **CJ's PowerScope** to the Start menu, writes a receipt to
`%LOCALAPPDATA%\CJ Apps\receipts\com.cjcombs.powerscope.json` and starts it. If PowerShell refuses to run
scripts, use `powershell -ExecutionPolicy Bypass -File .\install-windows.ps1`.

Updating: `.\install-windows.ps1 -Pull` (fast-forwards `main` from the remote named `tanstafl`; refuses
over uncommitted changes or from another branch).

Checking it worked:

1. A colored battery appears in the notification area. Windows puts new icons in the overflow (**^**)
   at first: drag it onto the taskbar, or turn it on under Settings > Personalization > Taskbar >
   Other system tray icons.
2. Click it: the card pours up out of the icon. Shift-click for slow motion. Right-click for the menu.
3. To show only PowerScope's battery: card > gear > Taskbar > **Hide the Windows battery icon**, then
   **Restart Explorer now**.
4. Removing it: Quit from the menu, turn off Launch at sign-in and the hide switch first, then delete
   `%LOCALAPPDATA%\Programs\CJ's PowerScope`, the Start menu shortcut and `%LOCALAPPDATA%\CJ's PowerScope`.
