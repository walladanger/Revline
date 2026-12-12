# Recording quality, benchmark and Data logging & diagnostics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Honest recordings: one record pill everywhere with a quick menu, per-value quality marks and warnings written into the drive, an adapter benchmark that sizes the record options, System-data recordings with adapter traffic, and one Data logging & diagnostics settings page in the app's own look.

**Architecture:** Pure logic (drive format 2, quality tracking, benchmark maths and runner) lives in `obd_core` with unit tests. `VehicleRepository` wires it into polling and recording. UI: a shared `RecordPill` + quick menu, a quality pop-up, drive badges and a System tab in the viewer, and a new settings page that reuses the car page's pill tabs and absorbs the Debug log page.

**Tech Stack:** Flutter 3.50.1 / Dart 3.14, provider/ChangeNotifier, shared_preferences, `material_ui`, RevTokens (`context.rev`). Tests: `flutter test` (app), `dart test` (packages/obd_core).

**Spec:** `docs/superpowers/specs/2026-12-12-recording-quality-design.md`

## Global Constraints

- Branch `feature/PROD-040.18-recording-quality`; every commit message starts `PROD-040.18:` and ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_011a2h21emrisRz5FhEhK31N`.
- Read-only toward the car: the benchmark sends only Mode 01 PID requests and `ATRV`. No new writes.
- No VIN in benchmark keys or settings; no raw traffic in the debug log at Basic; `scrubSecrets` unchanged.
- No new dependencies. Don't run `dart format` over whole existing files.
- Old format-1 drives keep opening; format-2 additions only (spec 5.6).
- Defaults (spec): stale-after 2 s (choices 1/2/5/10 s); low spell when fresh < 80 % or ≥ 3 timeouts in a rolling 10 s window; recovered at fresh ≥ 90 % for 10 s; green badge ≥ 90 % (setting), amber ≥ 80 %, red below; slow sensors per cycle 3 (1/3/6); voltage every 5 s (1/5/15 s); link snapshot every 10 s; quick benchmark three 5 s steps of 1, 4, 16 sensors.
- Copy fixed by the spec: menu items "Gauges on screen", "Fast set (N)", "Every supported (N)", "My saved set (N)" / "Pick sensors…", "Include system data", "Quick benchmark"; "slow on this adapter"; "run a benchmark"; event rows `quality low: <x> of <n> sensors stale, <t> timeouts in 10 s` and `quality recovered`; pop-up buttons "Keep recording" / "Stop" / "Open settings", "Don't warn again this recording"; page title "Data logging & diagnostics"; tabs "Recording", "Quality", "Benchmark", "Debug log"; CSV quality values `fresh`/`stale`/`timeout`/`nodata`.
- Version `0.1.19-recording.1+19` (app/lib/version.dart and pubspec); if the Agent tab merges first, take the next free number.
- AGENTS.md: PROD-040.18 in the tracker and README mirror, status kept current; PR evidence lists commands and counts; independent review stated as pending unless one runs.

## Review Focus

1. **Native dongle link (no ELM traffic stream):** System data on a dongle must still record link snapshots and quality, write no traffic lines, and not throw. → test in Task 5.
2. **Link lost and reconnected mid-recording:** cells read before the drop must turn `timeout`/`stale`, then return to `fresh` after reconnect, not stay stale from an old timestamp. → test in Task 5.
3. **Car supports fewer sensors than a benchmark step asks for** (e.g. 9 supported, step wants 16): the step is capped at what's supported and labelled with the real count; the estimate uses real counts. → test in Task 3.
4. **Benchmark interrupted** (disconnect, or Record pressed): polling resumes, nothing saved, the UI shows "benchmark stopped". Benchmark refuses to start while recording. → test in Task 6.
5. **Stop recording with System data on:** the traffic subscription is cancelled, so no traffic lines are written after the end line, and a second recording without System data writes none. → test in Task 5.

---

### Task 1: Drive file format 2 (obd_core)

**Files:**
- Modify: `packages/obd_core/lib/src/session/drive_session.dart`
- Test: `packages/obd_core/test/session_test.dart`

**Interfaces:**
- Produces:
  - `const sessionFormat = 2;`
  - `enum CellQuality { fresh, stale, timeout, noData }` with `int get code` (0,1,2,3), `String get csv` (`fresh`/`stale`/`timeout`/`nodata`), `static CellQuality fromCode(int)`.
  - `SessionHeader` gains `final int? staleAfterMs; final bool system;` (JSON `staleAfterMs`, `system`; defaults null/false; omitted from JSON when null/false).
  - `class QualitySummary { final double fresh; final int lowSpells; final double lowSeconds; final String? worst; toJson(); fromJson(); }`
  - `SessionWriter.sample(double s, List<double?> values, {List<CellQuality>? quality})` — writes `"q"` only when any cell isn't fresh.
  - `SessionWriter.traffic(double s, String dir, String text, {int? ms})` — line `{"t":">"|"<"|"!","s":..,"x":..,"ms":..}`.
  - `SessionWriter.end([double? s, QualitySummary? quality])`.
  - `DriveSession` gains `List<List<CellQuality>>? quality` (per channel, aligned with samples; null for format 1 or no `q` ever), `List<SessionTraffic> traffic`, `QualitySummary? qualitySummary`, `bool get system`.
  - `class SessionTraffic { final double s; final String dir; final String text; final int? ms; }`
  - `SessionSummary` gains `QualitySummary? quality` (read by `scan` from the end line).

- [ ] **Step 1: Write the failing tests** in `session_test.dart`:
  - `format 2 round trip keeps quality, traffic and summary`: write header (`staleAfterMs: 2000, system: true`), two samples (second with `quality: [fresh, stale]`), one `traffic(1.0, '>', '010C')`, one `traffic(1.03, '<', '41 0C 1A F8', ms: 30)`, `end(2.0, QualitySummary(fresh: .75, lowSpells: 1, lowSeconds: 1.0, worst: '0x10'))`; parse; expect `quality![1][1] == CellQuality.stale`, `quality![0][1] == CellQuality.fresh`, `traffic.length == 2`, `traffic[1].ms == 30`, `qualitySummary!.lowSpells == 1`, `system == true`, `header.staleAfterMs == 2000`.
  - `all-fresh samples write no q key`: the sample line text has no `"q"`.
  - `format 1 file still parses with no quality`: existing fixture → `quality == null`, `traffic.isEmpty`, `qualitySummary == null`.
  - `scan reads the quality summary from the end line`: `SessionSummary.scan(text).quality!.fresh == .75`.
- [ ] **Step 2: Run** `cd packages/obd_core && dart test test/session_test.dart` — Expected: FAIL (undefined `CellQuality`).
- [ ] **Step 3: Implement** the Interfaces above. Parse: a line with `"q"` sets quality for that row (missing `q` on a row = all fresh, once any row had `q`); lines with `"t"` become `SessionTraffic`.
- [ ] **Step 4: Run** the same command — Expected: PASS; then `dart test` (whole package) — all pass.
- [ ] **Step 5: Commit** `PROD-040.18: drive file format 2 with quality marks, traffic and summary`.

### Task 2: Quality tracking (obd_core)

**Files:**
- Create: `packages/obd_core/lib/src/session/quality.dart` (export from `obd_core.dart`)
- Test: `packages/obd_core/test/quality_test.dart`

**Interfaces:**
- Consumes: `CellQuality`, `QualitySummary` (Task 1).
- Produces:
  - `enum ReadOutcome { ok, timeout, noData }`
  - `CellQuality cellQuality({DateTime? lastOk, ReadOutcome? last, required DateTime now, required Duration staleAfter})` — `last == timeout` → timeout; `last == noData` → noData; `lastOk == null` → noData; age > staleAfter → stale; else fresh.
  - `class QualityThresholds { final double lowFresh; final double recoverFresh; final int lowTimeouts; final Duration window; }` defaults 0.80, 0.90, 3, 10 s.
  - `class QualityTracker { QualityTracker(QualityThresholds); QualityChange? add(double s, List<CellQuality> row, {int timeouts = 0}); bool get low; QualitySummary summary(); List<String> worstChannels(List<String> labels, {int max = 3}); }`
  - `sealed class QualityChange` with `QualityLow(double s, int staleCount, int total, int timeouts)` (its `String get event` = `quality low: <stale> of <total> sensors stale, <t> timeouts in 10 s`) and `QualityRecovered(double s)` (`event` = `quality recovered`).

- [ ] **Step 1: Write the failing tests:**
  - `cellQuality`: fresh at 1.9 s old, stale at 2.1 s, timeout wins over a recent ok, never-read → noData.
  - `spell starts below 80 % fresh over 10 s`: feed rows 1/s with 7 of 10 fresh → first `add` that makes the window's fresh share < 0.80 returns `QualityLow` with `staleCount` 3, `total` 10; later rows return null while still low.
  - `three timeouts in the window start a spell` even at 100 % fresh.
  - `recovers only after 10 s at ≥ 90 %`: after a spell, 9 s of all-fresh rows → null; the row completing 10 s → `QualityRecovered`.
  - `summary`: fresh share over all cells, `lowSpells`, `lowSeconds` (open spell counted to last row), `worst` = label with most non-fresh cells.
  - event text exactly `quality low: 3 of 10 sensors stale, 0 timeouts in 10 s`.
- [ ] **Step 2: Run** `dart test test/quality_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement** with a deque of `(s, fresh, total, timeouts)` pruned to `window`.
- [ ] **Step 4: Run** — Expected: PASS; full `dart test` passes.
- [ ] **Step 5: Commit** `PROD-040.18: quality marks and low-quality spells`.

### Task 3: Benchmark maths and runner (obd_core)

**Files:**
- Create: `packages/obd_core/lib/src/session/benchmark.dart` (export)
- Test: `packages/obd_core/test/benchmark_test.dart`

**Interfaces:**
- Produces:
  - `class BenchStep { final int sensors; final double hz; final double meanReplyMs; final double p95CycleMs; final int timeouts; final int noData; final Map<int, double> perPidMs; toJson/fromJson }`
  - `class BenchResult { final String adapterKey; final DateTime at; final String car; final bool quick; final bool demo; final List<BenchStep> steps; toJson/fromJson }`
  - `String adapterKey({required String name, required String kind, required String version})` → `'$kind|$name|$version'`.
  - `double? estimateHz(List<BenchStep> steps, int sensors)` — log-linear interpolation of hz over log(sensors) between neighbouring measured counts; clamp to the nearest end outside the range; null when steps empty.
  - `double estimateStaleSeconds({required int slowCount, required int slowPerCycle, required double hz})` = `slowCount / (slowPerCycle * hz)` (0 when slowCount == 0).
  - `bool isSlow({double? hz, double staleSeconds = 0, required Duration staleAfter})` → hz == null ? false : hz < 2 || staleSeconds > staleAfter seconds.
  - `Future<BenchResult?> runBenchmark({required Future<Map<int, PidReading>> Function(List<PidDef>) read, required List<PidDef> supportedFast, required List<int> counts, required Duration perStep, required String adapterKey, required String car, required bool quick, bool demo = false, bool Function()? cancelled, DateTime Function() now = DateTime.now})` — per step, read the first `min(count, supportedFast.length)` PIDs repeatedly for `perStep`; a PID missing from the result counts as noData; an `ElmException` timeout counts as a timeout; returns null if `cancelled()` turns true; dedupes steps whose capped count repeats.
  - `const quickCounts = [1, 4, 16]; const quickStep = Duration(seconds: 5);`

- [ ] **Step 1: Write the failing tests:**
  - `estimateHz` with steps (1 → 14, 4 → 9, 16 → 2.1): at 4 → 9; at 8 → between 9 and 2.1 and equals `exp` of the log-linear midpoint (`hz = 9 * pow(2.1/9, 0.5)` ≈ 4.35, within 0.01); at 32 → 2.1; at 1 → 14.
  - `estimateStaleSeconds(slowCount: 30, slowPerCycle: 3, hz: 5) == 2.0`.
  - `isSlow(hz: 1.5, staleAfter: 2 s)` true; `isSlow(hz: 5, staleSeconds: 2.5, staleAfter: 2 s)` true; `isSlow(hz: 5, staleSeconds: 1, ...)` false.
  - `runBenchmark caps steps at supported count` (Review Focus 3): 9 supported, counts [1,4,16] → steps sensors [1,4,9].
  - `runBenchmark counts noData and timeouts`: fake `read` drops PID 0x10 and throws a timeout `ElmException` every 5th call → step has `noData > 0`, `timeouts > 0`.
  - `runBenchmark returns null when cancelled`.
  - `BenchResult json round trip`.
  (Use an injected `now` advancing per call so steps end deterministically.)
- [ ] **Step 2: Run** `dart test test/benchmark_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; full `dart test` passes.
- [ ] **Step 5: Commit** `PROD-040.18: adapter benchmark runner and estimates`.

### Task 4: Recording settings

**Files:**
- Modify: `app/lib/data/repositories/settings_repository.dart`
- Create: `app/lib/data/models/record_set.dart`
- Test: `app/test/recording_settings_test.dart`

**Interfaces:**
- Consumes: `BenchResult` (Task 3).
- Produces:
  - `enum RecordSet { gauges, fast, all, saved }` with `String get label` ("Gauges on screen", "Fast set", "Every supported", "My saved set").
  - `List<PidDef> pidsForSet(RecordSet set, {required Set<int> supported, required List<int> gaugePids, required List<int> savedPids})` — gauges = `{0x0C, ...gaugePids}`; fast = `VehicleRepository` fast set (move the `_fast` constant to `record_set.dart` as `const fastPids = {...}` and have `VehicleRepository` use it); all = every supported table PID; saved = `savedPids`; each filtered by `supported` when non-empty, in `pidTable` order.
  - SettingsRepository fields + setters (prefs key in brackets): `recordDefault` (`recDefault`, default gauges), `savedPids` (`recSaved`, []), `slowPerCycle` (`recSlow`, 3; choices 1/3/6), `voltEverySec` (`recVolt`, 5; 1/5/15), `includeSystemData` (`recSystem`, false), `csvQualityCols` (`recCsvQ`, true), `staleAfterSec` (`qStale`, 2; 1/2/5/10), `lowFreshPct` (`qLow`, 80), `recoverFreshPct` (`qRecover`, 90), `lowTimeouts` (`qTimeouts`, 3), `greenPct` (`qGreen`, 90), `qualityPopup` (`qPopup`, true), `benchResults` (`benchResults`, JSON list, newest first, max 20) with `BenchResult? latestBench(String adapterKey)`, `saveBench(BenchResult)`, `deleteBench(int index)`.
  - `QualityThresholds get qualityThresholds` from the pct fields.

- [ ] **Step 1: Write the failing tests:** defaults load as listed; each setter persists and reloads; `latestBench` picks the newest for a key and ignores other keys; list capped at 20; `pidsForSet(fast, supported: {0x0C,0x0D})` returns exactly those two; `pidsForSet(gauges, …)` always contains 0x0C.
- [ ] **Step 2: Run** `cd app && flutter test test/recording_settings_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; `flutter test` full suite passes; `flutter analyze` clean.
- [ ] **Step 5: Commit** `PROD-040.18: recording and quality settings, record sets`.

### Task 5: Quality and System data in VehicleRepository

**Files:**
- Modify: `app/lib/data/repositories/vehicle_repository.dart`, `app/lib/main.dart` (pass settings through, like `autoStopRecording`)
- Test: `app/test/recording_quality_test.dart` (reuse the `_CarTransport` / demo ELM setup from `rec_guard_test.dart` and `SimDongle` from `sim_dongle.dart`)

**Interfaces:**
- Consumes: Tasks 1–4.
- Produces on `VehicleRepository`:
  - fields set from settings: `int slowPerCycle = 3; Duration voltEvery = 5 s; Duration staleAfter = 2 s; QualityThresholds thresholds; bool csvQualityCols = true;`
  - per-PID state: `final Map<int, DateTime> lastOkAt; final Map<int, ReadOutcome> lastOutcome;` updated each cycle: PIDs in the result → ok + time; due PIDs missing → noData; whole-cycle `ElmException` timeout → timeout for all due PIDs; link lost → timeout for all polled PIDs.
  - `Future<void> startLog(List<PidDef> pids, Units u, {bool system = false})`
  - `bool get qualityLow`; `QualityLow? lastQualityLow`; `void Function(QualityLow, List<String> worst)? onQualityLow;`
  - `QualitySummary? lastSummary` (set at stop).
- Behaviour: each row computes `cellQuality` per channel; not-fresh cells are blank in CSV and null in the drive; CSV adds a `<label> q` column after each sensor when `csvQualityCols`; `QualityTracker.add` per row (with that cycle's timeouts) and writes its `event` text via `_logEvent`; `onQualityLow` fires on each new spell; header `staleAfterMs`; end line gets the summary. With `system`: subscribe to the ELM session's `traffic` stream (keep `manual` entries too; dir tx→`>`, rx→`<`, info/error→`!`; `ms` = rx time minus previous tx time) and write `SessionWriter.traffic`; every 10 s write snapshot `link` with `hz`, `cycles`, `timeouts`, `slowestMs`, `volt`. Dongle link: no traffic stream, link snapshots only. Cancel the subscription in `stopLog`.

- [ ] **Step 1: Write the failing tests:**
  - `stale cells are blank and marked`: demo car, `staleAfter: 100 ms`, record a slow PID with `slowPerCycle: 1` among many → parsed drive has some `CellQuality.stale` for it and the CSV `q` column contains `stale` with an empty value cell.
  - `a low-quality spell writes events and calls onQualityLow`: thresholds `lowFresh: 0.99` → drive events include a line starting `quality low:`; callback called once.
  - `summary is saved` → `DriveSession.qualitySummary != null` and `SessionSummary.scan(...).quality` matches.
  - `system data writes traffic and link snapshots` (ELM demo) → `traffic` non-empty, contains a `>` `010C`; a `link` snapshot exists for a recording ≥ 10 s (use a shortened link interval field `linkEvery` for the test).
  - Review Focus 1: `system data on a dongle writes link snapshots, no traffic, no error` (SimDongle).
  - Review Focus 2: `reconnect clears stale`: drop the link mid-recording → cells after the drop are `timeout`; after reconnect, the next rows are `fresh`.
  - Review Focus 5: `stop cancels traffic`: after `stopLog`, no line after the end line; a second recording without `system` has `traffic.isEmpty`.
  - `csvQualityCols false leaves the header as before`.
- [ ] **Step 2: Run** `flutter test test/recording_quality_test.dart` — FAIL.
- [ ] **Step 3: Implement.** Replace the hard-coded `3` round-robin and 5 s voltage with the fields.
- [ ] **Step 4: Run** — PASS; full `flutter test` passes (update `rec_guard_test`/`drives_test` expectations only where the CSV header or format number legitimately changed); analyze clean.
- [ ] **Step 5: Commit** `PROD-040.18: quality marks, warnings and system data in recordings`.

### Task 6: Benchmark in VehicleRepository

**Files:**
- Modify: `app/lib/data/repositories/vehicle_repository.dart`
- Test: `app/test/benchmark_repo_test.dart`

**Interfaces:**
- Consumes: `runBenchmark`, `adapterKey`, `quickCounts`, `quickStep` (Task 3); `SettingsRepository.saveBench` (Task 4).
- Produces: `bool get benchmarking`; `String? benchmarkNote` ("benchmark stopped" etc.); `String get currentAdapterKey`; `Future<BenchResult?> runBench({required List<int> counts, required Duration perStep, required bool quick})` — refuses (returns null, note "Stop recording first") while `logging`; holds polling (`_hold = true`), reads via the connected dongle or ELM `readPids`, supported fast PIDs = `fastPids ∩ supported` then other supported to fill; restores `_hold` in `finally`; cancelled when the link drops or `startLog` is called (and `startLog` waits for the cancel to land); sets `demo` from `isDemo`. Saving is the caller's job (UI), so repo stays settings-free.

- [ ] **Step 1: Write the failing tests:** `runBench on the demo ELM returns three steps`; `refuses while recording`; Review Focus 4: `disconnect mid-benchmark returns null, note "benchmark stopped", polling resumes` (values keep updating after); `startLog during a benchmark cancels it and records normally`.
- [ ] **Step 2: Run** `flutter test test/benchmark_repo_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; full suite passes.
- [ ] **Step 5: Commit** `PROD-040.18: run the adapter benchmark from the connected link`.

### Task 7: One record pill and the quick menu

**Files:**
- Create: `app/lib/ui/features/record/record_pill.dart` (move `RecGlow` here from `rec_pill.dart`; delete `rec_pill.dart` and `RecPill`)
- Create: `app/lib/ui/features/record/record_menu.dart`, `app/lib/ui/features/record/bench_card.dart`
- Modify: `app/lib/ui/shell.dart` (remove `_StudioRecordPill`; both bar branches use `RecordPill`; `startGaugeLog` → `startRecording(context, v, RecordSet set, {bool? system})`)
- Test: `app/test/record_pill_test.dart`; update `studio_presets_test.dart`, `header_shots_test.dart`, any test finding `rec-pill`

**Interfaces:**
- Consumes: Tasks 4–6.
- Produces: `RecordPill({required VehicleRepository v})` with keys `rec-pill` (main), `rec-menu` (chevron), `rec-label`; `void startRecording(BuildContext, VehicleRepository, RecordSet, {bool? system})`; `String estimateLabel(...)` helper in `record_menu.dart` returning `≈ N Hz`, `slow on this adapter`, `run a benchmark` or `demo`; `Future<void> showBenchCard(BuildContext, BenchResult)`.
- Behaviour per spec 5.1/5.2: idle "Record", recording "Stop · m:ss" (tabular figures, 250 ms tick as old `RecPill`), low quality → amber (`t.warn`) pill and glow, label suffix " · low"; tooltip shows rows; disabled until connected; chevron disabled while recording. Menu rows: the four sets (counts in brackets; "Pick sensors…" opens Settings → Recording when no saved set), the "Include system data" checkbox (persists `includeSystemData`, shows `~N MB/h` from the estimate: `hz * (sensors * 2 lines * 40 bytes) * 3600 / 1e6`, rounded), "Quick benchmark" with "last: <relative date>" or nothing; Quick benchmark runs `runBench(counts: quickCounts, perStep: quickStep, quick: true)`, saves via `saveBench`, shows `BenchCard` (`1: 14 Hz · 4: 9 Hz · 16: 2.1 Hz · 0 timeouts`). Phone narrow bar: pill fits (current Studio layout rules apply to every preset).

- [ ] **Step 1: Write the failing tests:**
  - `every preset shows the same record pill`: loop `Presets.all`, pump shell connected → finds `rec-pill` and `rec-menu`, never the old `REC` text.
  - `menu lists sets with estimates`: with a saved `BenchResult` for the demo key → "Gauges on screen" row shows `≈`; with none → "run a benchmark".
  - `slow set is marked, not hidden`: estimate under 2 Hz → "slow on this adapter" visible and the row still tappable.
  - `picking Fast set starts recording those PIDs` and does not change `recordDefault`.
  - `system data checkbox persists`.
  - `low quality turns the pill amber`: set `qualityLow` → label contains `· low`.
  - Golden/screenshot: regenerate `header_*` and add `record_menu_phone_studio_night.png`.
- [ ] **Step 2: Run** `flutter test test/record_pill_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; full suite; analyze clean.
- [ ] **Step 5: Commit** `PROD-040.18: one record pill with quick menu and quick benchmark`.

### Task 8: Quality pop-up, drive badges and System tab

**Files:**
- Create: `app/lib/ui/features/record/quality_popup.dart`, `app/lib/ui/features/drives/quality_badge.dart`
- Modify: `app/lib/ui/shell.dart` (wire `onQualityLow` to the pop-up), `app/lib/ui/features/drives/drives_view.dart` (`_DriveTile` badge), `app/lib/ui/features/drives/drive_viewer.dart` (badge in header, `DriveTab.system` segment when `session.system`, quality-greyed chart gaps already come from nulls), share step warning
- Test: `app/test/quality_ui_test.dart`

**Interfaces:**
- Consumes: `QualityLow`, `QualitySummary`, `SettingsRepository.greenPct/qualityPopup`.
- Produces: `QualityBadge({required QualitySummary? q, required int greenPct})` (`null` → nothing; green ≥ greenPct, amber ≥ 80, red below; text `92 % fresh`); `Future<void> showQualityPopup(BuildContext, QualityLow, List<String> worst, {required VoidCallback onStop, required VoidCallback onSettings, required VoidCallback onMute})`.
- Behaviour: pop-up once per spell; "Don't warn again this recording" mutes until the next recording; `qualityPopup == false` → no pop-up (events still written). System tab: traffic list (dir, time, text, ms) and link stats; tapping a row moves the chart cursor to its time. Sharing a drive whose header has `system: true` first shows "includes raw adapter traffic and your VIN" with Share / Cancel.

- [ ] **Step 1: Write the failing tests:** badge colours at 95/85/70 with greenPct 90, and green at 92 when greenPct 90 but amber at 92 when greenPct 95; pop-up shows the three buttons and the worst sensors; mute suppresses the next spell's pop-up in the same recording; `qualityPopup` off → none; drive list tile shows the badge for a format-2 fixture and none for format 1; viewer shows "System" only for a system drive; share warning appears only for system drives.
- [ ] **Step 2: Run** `flutter test test/quality_ui_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; full suite; analyze clean; screenshots `drives_quality_badges`, `drive_viewer_system_tab`, `quality_popup_phone`.
- [ ] **Step 5: Commit** `PROD-040.18: quality pop-up, drive badges and System tab`.

### Task 9: Data logging & diagnostics page

**Files:**
- Create: `app/lib/ui/core/pill_tabs.dart` (move `_Tabs` from `car_panel.dart` as public `PillTabs`; car panel uses it), `app/lib/ui/features/logging/logging_view.dart`, `app/lib/ui/features/logging/recording_tab.dart`, `quality_tab.dart`, `benchmark_tab.dart`, `debug_tab.dart`
- Modify: `app/lib/ui/features/settings/settings_view.dart` (Data card row "Data logging & diagnostics", subtitle `<debug level> · <default set>`; remove auto-stop from Behaviour), `app/lib/ui/features/debuglog/debug_log_view.dart` (delete `DebugLogView`/`_SettingsTab`; `openDebugLog(context)` opens `LoggingView(initialTab: 3)`; keep `LogLiveView`, `LogFilesTab`, export sheet)
- Test: `app/test/logging_view_test.dart`; rewrite `app/test/debug_log_view_test.dart` against the new tab keeping its existing behaviour checks (level change, cap, write-error card, ended-early card, export)

**Interfaces:**
- Consumes: Tasks 3, 4, 6, 8.
- Produces: `LoggingView({int initialTab = 0})`, `Future<void> openLoggingView(BuildContext, {int tab = 0})`; keys `logging:tab:<i>`, existing `debug:*` keys kept on the restyled controls.
- Look: same page frame as other pushed pages in the app, `SectionLabel` + `RevCard` + app switches; `PillTabs` at the top; no `AppBar` `TabBar`, no `RadioListTile`, no `SegmentedButton` (levels and choices as tappable `RevCard` rows with a check mark, the pattern Settings → Style uses). Debug log tab: level, size limit, this run, then Live and Files as sections (Live shows the last lines with "Open full view"), Export button.
- Tabs per spec 5.7: Recording (default set, saved-set picker as a checklist of supported/known PIDs, slow per cycle, voltage every, include system data, CSV quality columns, auto-stop), Quality (stale-after, low/recover %, timeouts, green badge from, pop-up), Benchmark (connected adapter name, counts chips 1/4/8/16/all, seconds 5/10/30, Run, progress, report with per-sensor ms, p95 cycle, timeouts/noData, slowest sensors; saved results list with delete).

- [ ] **Step 1: Write the failing tests:** Settings shows "Data logging & diagnostics" and no "Debug log" row; tapping opens four pill tabs; `openDebugLog` lands on the Debug log tab; no `TabBar`/`RadioListTile`/`SegmentedButton` in the page (`find.byType(...)`, findsNothing); auto-stop switch lives on Recording and toggles the same setting; changing stale-after persists; benchmark tab Run disabled when disconnected; restyled debug checks from the old test pass.
- [ ] **Step 2: Run** `flutter test test/logging_view_test.dart test/debug_log_view_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; full suite; analyze clean; screenshots `logging_{recording,quality,benchmark,debug}_phone` and desktop for Studio Night and one other preset.
- [ ] **Step 5: Commit** `PROD-040.18: Data logging & diagnostics settings page`.

### Task 10: Docs, version and tracker

**Files:**
- Modify: `app/lib/version.dart`, `app/pubspec.yaml`, `docs/CHANGELOG.md`, `docs/SPEC.md`, `AGENTS.md`, `README.md`

- [ ] **Step 1:** Version `0.1.19-recording.1+19`. CHANGELOG entry `## 0.1.19-recording.1 - <date> (feature/PROD-040.18-recording-quality, on top of main 54ffb31)` listing the user-visible changes and the test counts. SPEC: recording section updated (format 2, quality, System data, benchmark, settings page).
- [ ] **Step 2:** AGENTS.md roadmap: add `- [ ] PROD-040.18 — Recording quality, adapter benchmark and Data logging & diagnostics page — REVIEW (Claude)` under PROD-040.16 plus a task record (owner, branch, base SHA, acceptance criteria = spec §3 goals, evidence = commands and counts, independent review pending, not proven on a real car); README mirror updated in the same commit.
- [ ] **Step 3: Run** `cd packages/obd_core && dart test` and `cd app && flutter analyze && flutter test` — Expected: all pass, analyze clean; record counts in CHANGELOG and the task record.
- [ ] **Step 4: Commit** `PROD-040.18: version, changelog, spec and tracker`.
