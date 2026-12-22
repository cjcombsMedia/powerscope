# Value receipt: CJ's PowerScope (append-only)

The full per-iteration ledger with running totals is [`docs/VALUE_RECEIPT.md`](docs/VALUE_RECEIPT.md).
This file follows the global project rule: one block per iteration, never rewritten. Rate $100/hr.

## 2026-11-26 22:15 · Iteration 21 · Windows app

- **Shipped:** the Windows 11 app in `windows/`: the Mac card ported to WinUI 3 + Win2D (same layout,
  colors, rolling digits, gauge spring, flow dots, LIVE pulse, genie and spring), a taskbar battery icon,
  Windows power readers (battery IOCTLs, RAPL energy meter, per-app CPU energy), sleep/screen/session
  pausing with EcoQoS, settings (including hiding Windows' battery icon through its documented policy),
  an installer and a one-command check.
- **Files:** 43 C# files added (8,346 lines), plus `install-windows.ps1`, `check.ps1`, `check.sh`,
  `global.json` and the app icon; README, INSTALL, STANDARDS, STORY and the ledger edited.
- **Builds / installs:** about 30 builds; installed to `%LOCALAPPDATA%\Programs\CJ's PowerScope` three times after CJ's OK.
  Errors fixed: 14 compile/analyzer errors, 3 test expectations, ring gradient seams, tray glyph halos.
- **Tokens this iteration:** 294 in / 280,688 out / 560,385 cache writes / 54,202,946 cache reads
  (measured from this session's transcript). Running total: docs/VALUE_RECEIPT.md.
- **Plan usage:** 31% of the 5-hour window.
- **Manual-equivalent:** ~40 h ESTIMATE (~$4,000); this round saved ~38.9 h, ~$3,890 ESTIMATE.
  Running: ~157 h saved, ~$15,705 ESTIMATE.

## 2026-11-26 22:25 · Iteration 21 (continued) · Live check and power fix

- **Shipped:** live install verified (card, Acrylic, genie both ways, taskbar icon); the closing genie
  now carries the app list; frame cost cut from 27 ms to under 1 ms (pre-blurred rolling glyphs, cached
  ring/background/chart/badge, layers only while fading, rolling digits replayed over the still image).
- **Measured:** card closed 0.05% of one core and 62 MB; card open ~6% of one core.
- **Tokens / value:** counted in the iteration 21 row of docs/VALUE_RECEIPT.md (same session).

## 2026-11-27 · Iteration 22 · Card beside CJ's Tools' battery

- **Shipped:** `--anchor x,y,w,h` for the Windows app: the card opens below, above or beside the given
  rectangle, inside the work area; a second launch hands the rectangle to the running copy.
- **Numbers:** 1 file added (CardAnchor), 5 edited; 6 new tests (30 total); 1 build, 1 install.
- **Tokens:** shared session with CJ's Tools iteration 09, counted in its receipt.
- **Manual-equivalent:** ~2 h ESTIMATE (~$200); saved ~1.7 h, ~$170 ESTIMATE. Running: ~158.75 h saved,
  ~$15,875 ESTIMATE.

## 2026-11-29 19:45 · Iteration 23 · The card wouldn't open

- **Fixed:** Windows refused the "show in task switchers" window setting while the genie window was being
  created; the error left the card controller stuck as "animating", so clicks on the tray icon and on
  CJ's Tools' battery did nothing. The setting is removed (tool-window style already covers it), and every
  animation now falls back to showing or hiding the card directly if it fails or never finishes.
- **Cleaned up:** accessory-row code Windows has no data for, an unused color, curve and helpers, and
  test-only methods nothing called.
- **Files:** 10 edited; check passes (30 tests); installed and the card verified opening.
- **Tokens:** 178 in / 84,972 out / 802,499 cache writes / 57,489,295 cache reads since the iteration 21
  row (includes iteration 21's live check). ~$19.62 ESTIMATE.
- **Manual-equivalent:** ~2 h ESTIMATE; saved ~1.6 h, ~$160 ESTIMATE. Running: ~160 h, ~$16,035 ESTIMATE.

## 2026-11-29 21:55 · Iteration 24 · Public on GitHub and TANSTAFL

- **Shipped:** both repos are public. GitHub `main` was 6 commits behind with no Windows build, so it was
  pushed up to TANSTAFL's `main` first. INSTALL.md now gives HTTPS clone commands that need no account, for
  Mac and Windows (`git clone -o tanstafl …` on Windows, because `-Pull` expects that remote name).
- **Checked first:** all 35 commits searched for keys, tokens, credential files and personal details, and
  the screenshots looked at; nothing sensitive. Both repos confirmed readable while signed out.
- **Files:** 4 edited (INSTALL.md, STORY, both receipts), 28 lines added and 14 removed in INSTALL.md;
  no builds or installs (no app code changed); 0 errors.
- **Tokens:** 46 in / 17,197 out / 104,213 cache writes / 2,739,659 cache reads (measured from this
  session's transcript, through the docs; model Claude Fable 5.2). ~$1.73 ESTIMATE at the Opus 5.5 rates the
  docs receipt uses. Running total: 5,676 / 1,310,737 / 10,118,552 / 364,278,394, ~$181.58 ESTIMATE.
- **Plan usage:** 15% of the 5-hour window (session usage tool).
- **Manual-equivalent:** ~1 h ESTIMATE (~$100); saved ~0.9 h, ~$90 ESTIMATE. Running: ~161.25 h,
  ~$16,125 ESTIMATE.

## 2026-11-30 21:58 · Iteration 25 · MIT license

- **Shipped:** `LICENSE` (MIT, Copyright (c) 2026 CJ Combs), a License section at the end of the README,
  and a standards entry with the source and date. The Gradle wrapper's Apache 2.0 notice is called out.
- **Also since the last block:** iteration 24's INSTALL.md fix pushed to both hosts and confirmed signed
  out; TANSTAFL's public exposure checked (1 public repo, registration off, Forgejo 15.0.11 with 15.0.12
  available); public repos listed on both accounts (1 on TANSTAFL, 9 on GitHub).
- **Files:** 1 added (LICENSE, 22 lines), 5 edited (README, STANDARDS, STORY, both receipts); no builds
  or installs (no app code changed); 0 errors.
- **Tokens:** 58 in / 19,524 out / 155,579 cache writes / 3,676,283 cache reads since the iteration 24
  block (measured from this session's transcript, through the docs; model Claude Fable 5.2). ~$2.37
  ESTIMATE. Running total: 5,734 / 1,330,261 / 10,274,131 / 367,954,677, ~$183.95 ESTIMATE.
- **Plan usage:** 13% of the 5-hour window (session usage tool).
- **Manual-equivalent:** ~0.5 h ESTIMATE (~$50); saved ~0.4 h, ~$40 ESTIMATE. Running: ~161.65 h,
  ~$16,165 ESTIMATE.

## 2026-11-30 14:40 · Iteration 26 · Listed everywhere, checked on two platforms

- **Shipped:** `cjapp.json` lists the Windows app next to the Mac app; the `cj-app` topic is on TANSTAFL
  as well as GitHub, so CJ's MacTools finds the source repo; both repos have a description; CI runs
  `check.sh` on macOS (Xcode 27.1) and `check.ps1` on Windows (.NET SDK 10.0.404) for every PR and push to main.
- **Fixed:** `check.sh` was committed without its executable bit, so it failed on every Mac.
- **Verified:** both repos clone anonymously over HTTPS; CJ's App Updater lists PowerScope from TANSTAFL
  and installed it in 16 s from an anonymous clone; Mac check passes in 9 s.
- **Files:** 7 edited or added (`cjapp.json`, `.github/workflows/ci.yml`, `check.sh` mode, INSTALL.md,
  STANDARDS, STORY, both receipts); 1 install (through the App Updater); 0 errors left.
- **Tokens:** 62 in / 29,847 out / 710,501 cache writes / 20,101,323 cache reads (measured from this
  session's transcript since iteration 19), ~$10.30 ESTIMATE; plus 38 / 13,607 / 21,872 / 3,063,714 in the
  session that merged it (measured, through the merge), ~$1.06 ESTIMATE. Together 100 / 43,454 / 732,373 /
  23,165,037, ~$11.36 ESTIMATE. Running total: 5,834 / 1,373,715 / 11,006,504 / 391,119,714, ~$195.31 ESTIMATE.
- **Plan usage:** 20% of the 5-hour window (session usage tool).
- **Manual-equivalent:** ~2.25 h ESTIMATE (~$225, including the merge); saved ~1.75 h, ~$175 ESTIMATE.
  Running: ~163.40 h, ~$16,340 ESTIMATE.
- **Numbering:** this block was written as iteration 25. It was done on the afternoon of 2026-11-30, before the MIT license of iteration 25, and merged after it.
  The merge kept both, renumbered this one to 26 and recomputed the running totals on top of iteration 25.

## 2026-12-05 14:05 · Iteration 27 · Desktop mode for Macs with no battery

- **Shipped:** the desktop card (where-the-watts-go dial, monthly cost, CPU, GPU, fan, chip and SSD
  tiles, Power supply → Mac → Devices flow, Draw and GPU chart, energy impact by app with share and
  wakeups), a ring-and-bolt menu bar icon with live watts, an electricity price setting, the first
  unit tests (13), and CI on TANSTAFL's Mac runner.
- **Fixed:** the app list's CPU % read Mach ticks as nanoseconds (24× low); `ghx` removed from
  `install-mac.sh --pull` and INSTALL.md.
- **Files:** 4 added (DesktopSensors, DesktopMath, DesktopViews, tests), about 16 edited; 4 Release
  builds and 1 install to /Applications; 3 build errors fixed along the way.
- **Tokens:** 200 in / 92,420 out / 846,830 cache writes / 24,489,997 cache reads (measured from this
  session's transcript, through the docs), ~$13.52 ESTIMATE. Running total: 6,034 / 1,466,135 /
  11,853,334 / 415,609,711, ~$208.83 ESTIMATE.
- **Plan usage:** 9% of the 5-hour window (session usage tool).
- **Manual-equivalent:** ~10 h ESTIMATE (~$1,000); saved ~8 h, ~$800 ESTIMATE. Running: ~171.40 h,
  ~$17,140 ESTIMATE.

## 2026-12-17 17:05 · Iteration 28 · Open it again, see the card

- **Shipped:** opening PowerScope while it's already running (Finder, Spotlight, `open -a`, or the
  Battery card on CJ's MacTools' notch shelf) now shows its card instead of doing nothing.
- **Fixed:** a second open of the running menu-bar app was ignored (no reopen handler).
- **Files:** 1 edited (`App.swift`) plus docs and 1 screenshot; 1 Debug build with tests, 1 Release
  build and 1 install to /Applications.
- **Tokens:** 46 in / 16,171 out / 538,523 cache writes / 11,491,493 cache reads (measured from the
  CJ's MacTools session transcript, from the request through these docs), ~$6.93 ESTIMATE. Running
  total: 6,080 / 1,482,306 / 12,391,857 / 427,101,204, ~$215.76 ESTIMATE.
- **Plan usage:** Enterprise plan, no 5-hour window reported.
- **Manual-equivalent:** ~1.5 h ESTIMATE (~$150); saved ~1.25 h, ~$125 ESTIMATE. Running: ~172.65 h,
  ~$17,265 ESTIMATE.

