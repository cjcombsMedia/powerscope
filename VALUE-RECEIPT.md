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
- **Builds / installs:** about 25 builds; not installed yet (waiting on CJ's OK to run it on screen).
  Errors fixed: 14 compile/analyzer errors, 3 test expectations, ring gradient seams, tray glyph halos.
- **Tokens this iteration:** 294 in / 280,688 out / 560,385 cache writes / 54,202,946 cache reads
  (measured from this session's transcript). Running total: docs/VALUE_RECEIPT.md.
- **Plan usage:** 31% of the 5-hour window.
- **Manual-equivalent:** ~40 h ESTIMATE (~$4,000); this round saved ~38.9 h, ~$3,890 ESTIMATE.
  Running: ~157 h saved, ~$15,705 ESTIMATE.
