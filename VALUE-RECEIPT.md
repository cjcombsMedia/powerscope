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
