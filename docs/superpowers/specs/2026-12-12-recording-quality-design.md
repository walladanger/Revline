# Recording, data quality, adapter benchmark and the Data logging & diagnostics page — design

**Task:** PROD-040.18 · **Branch:** `feature/PROD-040.18-recording-quality` from main `54ffb31` · **Date:** 2026-12-12 · **Owner:** Warwick (decisions), Claude (build)

## 1. Intent

Warwick: "I don't want to record 50 lines if all the data is wrong." A recording is only useful if you can trust it. Today Revline records one row per poll cycle and silently repeats the last value of any sensor it didn't read that cycle, so a slow ELM clone asked for 60 sensors produces a file full of seconds-old numbers that look current.

This work makes recordings honest and right-sized:

1. One record button on every preset (the Studio split pill) with a quick menu of what to record.
2. A quick adapter benchmark (one tap) and a detailed one (Settings), so the record options show what this adapter can really keep up with.
3. Every recorded value carries a quality mark; low quality raises a pop-up and is written into the recording itself.
4. A "System data" recording that adds the adapter traffic and link stats to the drive, on the same clock.
5. A new Settings → **Data logging & diagnostics** page that holds all of it, and absorbs the Debug log page, built in the same look as the rest of the app.

## 2. What exists today (main `54ffb31`)

- **Two record buttons.** Studio and Studio Night draw `_StudioRecordPill` (`app/lib/ui/shell.dart`): "● Record | ⌄", the chevron offers "gauges on screen" / "every supported sensor". All other presets draw `RecPill` (`app/lib/ui/features/record/rec_pill.dart`): "● REC", no menu. Both use `RecGlow` while recording.
- **What a recording writes** (`VehicleRepository._startLog`, `_writeLogRow`): a CSV in display units (`time_s`, one column per PID, `voltage (V)`, `event`) and a `.revline` drive file (JSON Lines, `packages/obd_core/lib/src/session/drive_session.dart`, `sessionFormat = 1`): header (app, source, car identity, adapter, channels), snapshots already read (identity, codes, freeze, readiness, modules), one sample line per poll cycle, event lines, end line.
- **Fidelity.** One row per poll cycle (rate = adapter cycle rate, the Hz in the top bar). The 16 `_fast` PIDs are read every cycle; all others round-robin 3 per cycle (all on cycle 0). Voltage every 5 s. Rows write `values[pid]`, the last value ever read, with no age. ms timestamps.
- **Adapter traffic** is not in recordings. It exists as `v.traffic` (the Terminal's list, "Show polling" switch) and in the debug log at Verbose (app-wide, rolling, capped). The Terminal save button keeps manual commands only. More → "Copy diagnostics" is a 300-line summary.
- **Auto-stop** exists (`autoStopRecording`, 5 min quiet, Settings → Behaviour). There is **no** auto-start recording (an earlier chat reply suggested "turn on auto-record"; that setting does not exist and is not added here).
- **Debug log page** (`app/lib/ui/features/debuglog/debug_log_view.dart`): its own Material `Scaffold` with `AppBar`, underline `TabBar` (Settings / Live / Files), `RadioListTile` levels and a `SegmentedButton` size limit. Visually different from the rest of the app (glass top bar, `RevCard`s, pill tabs as on the car page's Overview / Service / Codes / Details).

## 3. Goals, non-goals, anti-goals

**Goals**
- Same record pill on every preset, phone and desktop.
- Quick menu: pick what to record in one tap; run a quick benchmark in one tap.
- Each record option shows the expected rate on the connected adapter, from its last benchmark.
- Every value in a recording is marked fresh / stale / timed out / no data.
- Low quality: pop-up once per spell, plus an event row, plus a quality summary saved with the drive.
- System data: adapter traffic and link stats in the same drive file.
- One settings page for recording, quality, benchmark and debug log, in the app's own look.
- Old (format 1) drives still open everywhere.

**Non-goals**
- Multi-PID requests per frame, CAN sniffing, faster polling strategies (separate work).
- Auto-start recording.
- Changing what live gauges show (quality marks are for recordings; the Live page is unchanged except via the shared poll loop).

**Anti-goals (failure even if it "works")**
- Silently dropping or rewriting data. Quality is marked, never hidden.
- A pop-up that repeats every cycle or blocks recording.
- The benchmark sending anything but ordinary read requests.
- A second record button style creeping back on any preset.

## 4. Approaches considered

- **A. Extend the drive file (chosen by Warwick).** Quality marks, quality events, the summary, link stats and System-data traffic all go in the `.revline` file (format 2). The CSV gains a quality column per sensor. One drive = one file; the viewer, the Agent tab and SmolAgent read everything from it. Cost: format bump plus a reader that keeps opening format 1.
- **B. Sidecar quality/traffic file per drive.** Format untouched, but the files separate when shared or moved and the viewer has to stitch them.

## 5. Design

### 5.1 The record pill (all presets)

- `_StudioRecordPill` becomes the only record button, moved to `app/lib/ui/features/record/` as `RecordPill`; `RecPill` is deleted, `RecGlow` kept. Every preset's top bar uses it.
- Main tap: idle → start the **default record set** (Settings, default "Gauges on screen"); recording → stop and offer the drive (existing `stopLogAndOffer`).
- Label: idle "Record"; recording "Stop · m:ss" (elapsed, tabular figures, as `RecPill` showed) — *Claude's call: time is more useful at a glance than the row count; rows move to the tooltip.*
- Greyed until an adapter is connected (as today). Chevron disabled while recording.
- **Quality state:** while a low-quality spell is active the pill and its glow turn amber (`t.warn`) instead of red, label "Stop · m:ss · low". Semantics label says "data quality low".

### 5.2 Quick menu (the chevron)

Anchored menu, same on phone and desktop:

```
 Gauges on screen          ≈ 9 Hz
 Fast set (16)             ≈ 4 Hz
 Every supported (48)      slow on this adapter
 My saved set (12)         ≈ 3 Hz      (or "Pick sensors…" if none saved)
 ──────────────
 ☐ Include system data     ~35 MB/h
 ──────────────
 Quick benchmark            last: 3 days ago
```

- Picking a set starts recording it immediately (doesn't change the default).
- "Include system data" is a checkbox remembered until changed; it applies to whichever set starts next, and shows the estimated file growth.
- Right-hand estimate comes from the connected adapter's last benchmark (5.4). No benchmark yet → "run a benchmark" in muted text. Estimate below the **slow threshold** (stale age > stale-after setting, or rate < 2 Hz) → "slow on this adapter" in amber. Options are marked, never hidden.
- Demo mode: estimates labelled "demo".

### 5.3 Data quality

**Per-value state** (new in `VehicleRepository`): for every polled PID keep `lastReadAt` and `lastOutcome` (`ok`, `timeout`, `noData`). The poll loop sets them from `readPids` results (a requested PID missing from the result = `noData`, or `timeout` when the cycle hit an `ElmException.timeout`).

**Mark per recorded cell**, at write time:
- `fresh` — read OK within **stale-after** (setting, default 2 s; choices 1 / 2 / 5 / 10 s)
- `stale` — last OK read older than stale-after
- `timeout` / `noData` — the last attempt failed that way

Not-fresh cells are written **blank** (CSV) / `null` (drive file) instead of repeating the old value; their mark says why. *Claude's call: the old value is still recoverable from the last fresh row, and a blank can't be mistaken for a live reading.*

**Low-quality spell:** over a rolling 10 s window, fresh share of recorded cells < 80 %, or ≥ 3 timeouts → spell starts. Fresh share ≥ 90 % for 10 s → spell ends. *Thresholds are Claude's calls, exposed in Settings → Quality.*

On spell start:
- event row: `quality low: 6 of 18 sensors stale, 4 timeouts in 10 s`
- pop-up (once per spell): what's wrong in one line, the slowest sensors named, buttons **Keep recording** / **Stop** / **Open settings**, and "Don't warn again this recording". Recording continues underneath. Setting to turn the pop-up off (event rows still written).

On spell end: event row `quality recovered`.

**Summary** at stop: fresh share, number of low spells, total low seconds, worst sensor. Saved in the end line; shown as a badge in the drive list and drive viewer (green ≥ 90 % fresh, amber ≥ 80 %, red below). *Warwick: 95 % is a sports-car bar; most cars don't need it. The green line is a setting in Settings → Quality (default 90 %) for a car that does.*

### 5.4 Benchmark

Read-only: Mode 01 PID requests the car already answers for live data, plus `ATRV`. Safe with the ignition on or the engine running. Not available while recording. Normal polling is held (existing `_hold`) and resumes after.

- **Quick (menu, no options, ~15 s):** three 5 s steps reading 1 sensor (RPM), 4 sensors, 16 sensors (or as many fast sensors as the car supports). Result card: rate per step, mean reply time, timeouts, e.g. `1: 14 Hz · 4: 9 Hz · 16: 2.1 Hz · 0 timeouts`.
- **Full (Settings → Benchmark):** choose sensor counts (1, 4, 8, 16, all supported) and seconds per step (5 / 10 / 30). Report adds per-sensor reply time, cycle jitter (p95 cycle time), timeouts and NO DATA per sensor, and a "slowest sensors" list.
- **Saved per adapter** (key: adapter name + link kind + firmware version) with date and car. Kept in app settings (no VIN in the key). Settings lists past results; delete per result.
- **Estimates** for any set size: interpolate rate between measured points (log-linear between neighbours, clamp at ends); stale age for the round-robin part = slow-sensor count ÷ (slow-per-cycle × rate).

### 5.5 System data recording

When "Include system data" is on, the drive file also gets:
- **traffic lines**, from the same source as the Terminal's list (`v.traffic`): `{"t":">","s":12.345,"x":"010C"}` and `{"t":"<","s":12.379,"x":"41 0C 1A F8","ms":34}` (direction, time, text, reply time).
- **link snapshot every 10 s**: `{"k":"link","s":..,"hz":..,"cycles":..,"timeouts":..,"slowestMs":..,"volt":..}`.
- header field `"system": true`.

CSV is unchanged by System data (traffic doesn't fit columns). The drive viewer gets a "System" tab: the traffic list and link stats, scrolling with the chart's time cursor.

Size: traffic is the bulk; the menu shows an estimate from the benchmark rate. The drive stays local like every drive; sharing a System drive shows "includes raw adapter traffic and your VIN" on the share step. *Claude's call; matches the rule that raw traces and VINs stay local unless you choose to share.*

### 5.6 Drive file format 2

`sessionFormat = 2`. Additions only:
- sample line: optional `"q"` array parallel to `"v"`, present only when any cell isn't fresh; codes `1` stale, `2` timeout, `3` noData (fresh cells `0`).
- header: `"staleAfterMs"`, `"system"`.
- end line: `"quality": {"fresh":0.92,"lowSpells":2,"lowSeconds":41,"worst":"0x10"}`.
- new line kinds: traffic (`"t"`), link snapshot (`"k":"link"`), quality events are ordinary `"e"` events.

Reader: format 1 and 2 both open. Checked against today's `DriveSession.parse`: it doesn't reject a higher `format`, reads `v` and ignores `q`, turns `{"k":"link"}` into an ordinary snapshot, and skips lines with none of `v`/`e`/`k`/`end` (traffic lines) — so an older Revline opens a format-2 drive, just without the marks or traffic. Format 2 not-fresh cells are `null`, which today's reader already shows as gaps. The Agent tab's `read_drive` tool needs the same check once that branch merges.

CSV: header becomes `time_s, <sensor> (<unit>), <sensor> q, …, voltage (V), event` — one `q` column after each sensor, values `fresh`/`stale`/`timeout`/`nodata`. Setting to leave the q columns out.

### 5.7 Settings → Data logging & diagnostics

Replaces the "Debug log" row in Settings → Data with **Data logging & diagnostics** (subtitle: current debug level and default record set). The page uses the app's own look: `RevCard`s, `SectionLabel`s, the pill tab strip used on the car page, app switches and pickers. No Material `AppBar` + underline tabs, no `RadioListTile` list.

Tabs:
1. **Recording** — default record set (Gauges / Fast / Every supported / My saved set); My saved set sensor picker; slow sensors read per cycle (1 / 3 / 6, default 3); voltage every (1 / 5 / 15 s, default 5); include system data by default; CSV quality columns on/off; auto-stop (moved here from Behaviour, same setting).
2. **Quality** — stale-after; low-quality thresholds (fresh share, timeouts in 10 s); green badge from (default 90 %); warning pop-up on/off.
3. **Benchmark** — run full benchmark (5.4); saved results per adapter.
4. **Debug log** — everything the current Debug log page has, restyled: level (Basic / Detailed / Verbose with the existing blurbs), size limit, this run's file, live view, files, export. Warnings (write error, ended early) stay as highlighted cards.

`openDebugLog(context)` callers land on this page's Debug log tab. More → "Copy diagnostics" is unchanged.

## 6. Constraints

- Read-only: no new writes to the car; benchmark is Mode 01 + `ATRV` only.
- No secrets, VINs or raw traces in logs at Basic; existing `scrubSecrets` unchanged.
- Clean-room code, no new dependencies expected.
- Don't run `dart format` over whole existing files.
- AGENTS.md: task PROD-040.18 claimed in the tracker + README mirror on this branch; branch, commits and PR carry the ID; PR evidence includes test commands and results; independent review pending unless a separate reviewer runs.
- Commit trailers: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`, `Claude-Session: https://claude.ai/code/session_011a2h21emrisRz5FhEhK31N`.
- Merge to main only when Warwick says.

## 7. Left to the builder

Exact widget structure, how `readPids` failures are attributed per PID on the ELM vs native dongle paths, the interpolation helper's home, screenshot test list, and how the traffic list is tapped (subscribe vs copy-on-cycle) — as long as the behaviour above holds.

## 8. Tracker note

The Agent tab was going to be PROD-040.5, but main has since used 040.5 for Ford MS-CAN / GM SW-CAN. The Agent tab gets PROD-040.17 when it merges; this work is PROD-040.18.
