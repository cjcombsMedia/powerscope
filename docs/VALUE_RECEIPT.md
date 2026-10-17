# Value receipt: PowerScope

- **Project:** PowerScope (macOS menu bar power-flow monitor)
- **Hourly rate:** $100/hr, from `~/.claude/PROJECT-RULES.md`. Confirm or correct it once; it won't be asked again.
- **Date started:** 2026-10-16

**How the numbers are made**
- **Tokens** are **measured**: summed from this session's transcript (`~/.claude/projects/…/d5c5107f….jsonl`), de-duplicated per API response. "In" means uncached input. The cache columns are prompt-cache writes and reads.
- **Cost** is an **ESTIMATE** of the API-equivalent price at Claude Opus 5.5 rates: $4 per million input tokens, $20 per million output, $0.20 per million cache reads, and $8 per million cache writes (2× input, for the 1-hour cache). The Max plan covers usage, so this isn't a bill.
- **Plan usage** is read from the session usage tool.
- **Manual hours** are always **ESTIMATES**.

| # · date | Summary | Tokens (in / out / cache write / cache read) | Est. cost | Est. manual hours (basis) | Actual elapsed | Hours saved · value | Other value |
|---|---|---|---|---|---|---|---|
| 01 · 2026-10-16 | First build: IORegistry discovery, menu bar glyph, NetPulse-style genie + spring, vibrancy card (gauge, flow, tiles, port badge, health, sparkline), settings, launch at login, debug renderer, README; installed to /Applications | 190 / 210,657 / 369,888 / 27,233,957 (through 12:52) | ~$12.62 ESTIMATE | 40 ESTIMATE (reverse-engineering undocumented power keys on macOS 27, a 17-file AppKit + SwiftUI app, custom animation, docs) | 1 h 12 m (includes waiting on the Metal question) | ~38.8 h · ~$3,880 ESTIMATE | Found macOS 27's moved battery keys; found the reliable charging-port signal; caught "IsCharging = Yes" while the battery was draining; tested Escape, click-outside and toggle with real events; plan usage 19% of the 5-hour window |
| 02 · 2026-10-16 | Gauge spark glow no longer clipped by its canvas; numbers change in place with a crossfade instead of a rolling digit that dipped and overshot by ~1 px | 110 / 55,607 / 461,200 / 25,123,680 | ~$9.83 ESTIMATE | 3 ESTIMATE (find two sub-pixel visual bugs, build a frame-by-frame measurement harness, compare four variants) | ~17 min | ~2.7 h · ~$270 ESTIMATE | Measured the bounce from screen recordings (0.9 px dip + overshoot before, ≤0.1 px after) instead of guessing; open/close left untouched as asked |
| 03 · 2026-10-16 | Rolling digits back, now landing without the ~1 px shift (own RollingText view); live once-a-second watts from the SMC with a self-checking battery sign; LIVE pill in the header | 96 / 71,407 / 101,946 / 26,964,600 | ~$7.64 ESTIMATE | 6 ESTIMATE (find a sub-pixel SwiftUI quirk, write a replacement view, reverse-engineer and validate SMC power keys, live indicator) | ~15 min | ~5.75 h · ~$575 ESTIMATE | Found that the registry refreshes only every 60 s; verified SMC PDTR = registry SystemPowerIn at 3 refreshes; frame-by-frame proof the new roll settles with no reversal |
| 04 · 2026-10-16 | Plugged-in devices show instantly (IOKit plug notifications + live per-port SMC power), with the device's name and port; rows stay steady while USB-PD negotiates | 64 / 59,055 / 644,344 / 20,171,519 | ~$10.37 ESTIMATE | 6 ESTIMATE (root-cause the 60 s delay, find per-port SMC keys, plug notifications, device naming, steadying logic, device tests) | ~13 min (includes two plug tests by CJ) | ~5.8 h · ~$580 ESTIMATE | Measured before/after with a real iPhone: up to 60 s → instant row, watts at ~1.5 s, name at ~2 s, instant removal; found the port's stale SOPMfgString |
| **Total** | 4 iterations | **460 / 396,726 / 1,577,378 / 99,493,756** | **~$40.46 ESTIMATE** | **55 ESTIMATE** | ~1 h 57 m | **~53.1 h · ~$5,305 ESTIMATE** | 3,701 lines of Swift across 18 files |
