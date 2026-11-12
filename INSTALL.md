# Installing CJ's PowerScope

CJ's PowerScope is a menu bar power monitor for the Mac, with companion apps for iPhone and Android.
The repo, the bundle ID (`com.cjcombs.powerscope`) and the process name (`PowerScope`) keep the short
name; the app you see is called "CJ's PowerScope".
Everything builds from this repo; there are no prebuilt downloads.

Repos (both private): `cj/powerscope` on TANSTAFL (`tanstafl.devservers1313.space`, the source)
and `github.com/cjcombsMedia/powerscope` (the second copy). The easiest way on any Mac: CJ's
MacTools → App Updater → CJ's PowerScope → **Install** (or **Update**). It clones from TANSTAFL
and runs the same script as below.

## What you need

- **Mac app:** macOS 14 or later and Xcode 27 (the App Store build). Nothing else; the app is
  signed to run locally, so no Apple ID or team is needed.
- **iPhone app (optional):** an iPhone on iOS 17 or later connected by cable, and the signing team
  in `project.yml` (automatic signing).
- **Android app (optional):** Android Studio's SDK with `adb`, and a phone on Android 9 or later
  connected with USB debugging on.
- **Repo access:** CJ's `ghx` wrapper with the `tanstafl` account (or `personal` for the GitHub
  copy). Without it, plain `git` with the GitHub personal key works too.

## First install on a new Mac

```bash
ghx clone tanstafl cj/powerscope ~/CLAUDE/Projects/powerscope
cd ~/CLAUDE/Projects/powerscope
ghx link personal cjcombsMedia/powerscope
./install-mac.sh
```

With `ghx` but no TANSTAFL account yet: `ghx clone personal cjcombsMedia/powerscope ~/CLAUDE/Projects/powerscope`.
Without `ghx`: `git clone git@github.com:cjcombsMedia/powerscope.git ~/CLAUDE/Projects/powerscope`
and then the same `./install-mac.sh`.

The script finds Xcode even when `xcode-select` points at the Command Line Tools, builds the
Release configuration, quits any running copy (by bundle ID), installs
`/Applications/CJ's PowerScope.app`, removes the old `/Applications/PowerScope.app` if it's still
there, launches the app and prints the commit it installed.

## Updating

In the repo folder:

```bash
./install-mac.sh --pull
```

`--pull` refuses to run over uncommitted changes, switches to `main` and pulls it through `ghx`
from the highest-priority account the clone has a remote for (TANSTAFL first, then GitHub
personal; plain git from `origin` without `ghx`), then builds and installs. Add `--ios` or `--android` to update a connected phone at the same time.

## Checking it worked

1. A colored battery appears in the menu bar (green, yellow or red by charge, with a bolt while
   charging or a plug when plugged in but not charging). If a menu bar manager hides new icons,
   look for it there.
2. Click it: the card pours out of the icon with the gauge, the Adapter → Mac → Battery flow,
   tiles, port, health, the five-minute chart and the apps using the most energy.
3. Right-click the icon for Settings and **Launch at Login**. If it was on before the rename, turn
   it off and on once so macOS records the new location.
4. Idle check (optional): with the card closed, `top -l 2 -s 15 -stats pid,command,cpu,idlew -pid $(pgrep -x PowerScope) | tail -1`
   should show about 0.0% CPU and a handful of wakeups.

## Phones

- **iPhone:** `./install-mac.sh --ios` with the iPhone connected builds `PowerScopeiOS`, installs
  and launches it. Trust the developer profile on the phone the first time if iOS asks.
- **Android:** `./install-mac.sh --android` (or `android/build.sh --install`) builds the debug APK
  and installs it over `adb`.
