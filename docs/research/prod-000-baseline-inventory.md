# PROD-000 — Baseline and requirement inventory

Task: PROD-000 (AGENTS.md §5). Owner: Lead Programmer (OpenBot). Branch: `prod-000-baseline-inventory`.
Baseline: `main` @ `227359fec058d50c81f8b844ec062776ee5aaa2b` (fetched 2026-12-15 ~04:30 UTC).
Worktree: `C:/Users/Warwick/OpenBot/Shared/revline-wt-roadmap` (clean at inventory time).
This document is the committed evidence for PROD-000. It maps approved requirements to implementation
paths, tests and current evidence, records the tracker reconciliation needs, and lists gaps as proposed
child tasks. Test suites were **not run** for this task — PROD-020 owns the reproducible baseline run.

## 1. Baseline record

| Item | Value |
|---|---|
| Default branch | `main` @ `227359fec` ("Merge pull request #27", 2026-12-14) |
| Repo | `walladanger/Revline`, public, MIT |
| App version | `0.1.19+19` (`app/pubspec.yaml`); CHANGELOG 0.1.19 dated 2026-12-13 |
| Latest release | `0.1.18-bluetooth.1+18 (54ffb31)` pre-release, 2026-12-12 |
| Toolchain | Flutter 3.50.1 / Dart 3.x (CI `FLUTTER_VERSION: 3.50.1`), Python 3 (tools + CI version steps) |
| CI | GitHub Actions: `builds.yml`, `bluetooth-checks.yml`, `create-apk.yml`, `defender-diagnostic.yml` |
| Local clone state | Primary clone `D:/GitHub/Revline` dirty on `feature/adapter-catalog-pids-recalls` (separate session — untouched); this task uses the worktree above |

## 2. Source tree inventory

| Area | Contents | Tests |
|---|---|---|
| `packages/obd_core` | 46 Dart files in `lib`; `src/`: adapters, care, computed, demo, dongle, elm, kline, log, monitors, packs, pids, serial, session, tp20, uds, vehicle | 34 `*_test.dart` files |
| `packages/serial_ffi` | Pure Dart FFI serial ports (Windows COM, Linux tty, macOS cu.*) | 1 test file |
| `app` | 103 Dart files in `lib`; MVVM+provider; `ui/features/`: care, codes, connect, dash, debuglog, drives, link, live, more, packs, record, service, settings, storage, terminal, vehicle | 36 `*_test.dart` files |
| `tools` | `build_version.py`, `test_build_version.py`, `icarsoft_fixtures.py`, `make-signing-key.{cmd,ps1}`, `test-windows-packages.ps1` | unittest via CI |
| `docs` | `SPEC.md` (approved v0.1, 2026-11-19), `CHANGELOG.md`, `session-format.md`, `obd2_kit-comparison.md`, `bluetooth-reliability.md`, `research/` (9 files), `reviews/` (1), `superpowers/` (plans, specs) | — |

Historical test counts (from CHANGELOG/records, **not re-run here**): obd_core 388–518, serial_ffi 14,
app 211–250 behavioural + skipped, across 2026-12-07…14 records.

## 3. CI state at baseline time

- `main` workflow_dispatch runs succeeded (Builds 2026-12-14, Create APK 2026-12-12/14).
- **All `pull_request` runs since 2026-12-15 03:45:59Z are `startup_failure` at 0s with 0 jobs**
  (Builds + Bluetooth reliability checks, PRs #43 and #44). Workflow blobs are byte-identical to
  main's proven-good files; githubstatus showed no incidents; repo Actions settings are normal.
  Evidence points at GitHub PR merge-ref preparation: PR #43 has no `refs/pull/43/merge` and
  `mergeable_state: unknown` despite a clean local test merge; PR #44's run was created 16 s after
  its push, before its (now-existing, valid) merge ref. Root cause reported to Repo Lead
  2026-12-15; Github Ops re-running #44's runs. **Until this clears, every PR check is unreliable —
  MERGE_READY gates cannot be evidenced from PR runs.**

## 4. Open coordination records (remote state at baseline)

Open PRs: #38 (claude/vag-uds-io-routine-control, draft), #39 (feat/prod-040.25-vag-pack-live, draft),
#40 (fix/prod-100-verify-and-reconcile), #41 (feat/prod-060.2-eight-stage-connect),
#42 (feat/prod-060.3-desktop-vehicle-simulator), #43 (codex/desktop-first-can-workspace, draft),
#44 (feat/prod-040.25d-pack-live-ui, draft; base #39).
Open issues: #26 (PROD-100.1), #30 (eight-stage connect), #31 (desktop vehicle simulator), #34 (PROD-100.2).
In-flight tracker states: `codex/desktop-first-can-workspace` proposes PROD-040.25–.34 and PROD-060.2/.3;
`feat/prod-040.25*` proposes PROD-040.25/.25d. Reconcile by task ID; do not overwrite.

## 5. Requirement map (docs/SPEC.md → code, tests, evidence)

Classification: **verified** = code + automated tests present on main; **partial** = some pieces present;
**unverified** = present but hardware/manual acceptance outstanding; **missing** = not found in code.
"Gate" = the PROD task that owns integration/verification evidence.

### P0 — must ship

| Req | Implementation | Tests / evidence | Class | Gate |
|---|---|---|---|---|
| P0-1 Transports (Demo, BLE, Classic SPP, Wi-Fi TCP+Find, USB serial, line-speed) | `app/lib/data/services/` (ble_transport.dart et al.), `packages/serial_ffi`, `obd_core/lib/src/demo`, `adapters` | transports_test, ble_transport_test, bluetooth_connection_test, native_vehicle_connection_test, serial_test, serial_ffi_test | verified (hardware runs unverified) | PROD-050/060 |
| P0-2 ELM init sequence + protocol display + voltage | `obd_core/lib/src/elm`, `session` | handshake_test, session_test, protocols_test | verified | PROD-030 |
| P0-3 Supported-PID discovery (00/20/40 chain, union) | `obd_core/lib/src/pids` | adapters_and_pids_test, multi_pid_fallback_test, pids_uds_tables_test, read_pid_all_test | verified | PROD-030/040.17 |
| P0-4 Live gauges (4–8 cards, styles, RPM LED, min/max, Hz) | `app/lib/ui/features/live`, `dash` | gauge_glow_test, studio_presets_test, app_smoke_test | verified | PROD-060 |
| P0-5 Codes 03/07/0A + freeze + readiness + gated clear | `app/lib/ui/features/codes` | app_smoke_test, just_works_test (clear gating) | verified (hardware unverified) | PROD-050 |
| P0-6 Vehicle: VIN decode, ECU name, cal ID, adapter, protocol | `app/lib/ui/features/vehicle`, `obd_core/lib/src/vehicle` | vehicle_repository_test, header_details_test | verified | PROD-060 |
| P0-7 Care: odometer (PID A6), schedule, km/mi, urgency colors | `app/lib/ui/features/care`, `obd_core/lib/src/care` | care tests in obd_core_test/vehicle_repository_test; reminders_test | verified | PROD-060 |
| P0-8 Terminal: raw commands, history, chips | `app/lib/ui/features/terminal` | log_wiring_test, debug_log_test (Basic log) | verified | PROD-060 |
| P0-9 CSV logging of watched PIDs, keeps logging off Live | `app/lib/ui/features/record`, `obd_core/lib/src/log` | exporter_test, log_test, rec_guard_test | verified | PROD-050 |
| P0-10 Link: desktop WS server + QR, phone streams, token-checked | `app/lib/ui/features/link` | app_smoke_test | verified (mDNS discovery is P1, see gaps) | PROD-050 |
| P0-11 Style presets (Garage/Telemetry/Workshop/Glass/Studio) | `app/lib/ui/core/tokens.dart` | studio_presets_test, glass_bars_test | verified | PROD-060 |
| P0-12 Units metric/imperial persisted | `app/lib/ui/core/units.dart`, settings_repository | units in vehicle_repository_test | verified | PROD-060 |

### P1 — fast follow

| Item | Evidence on main | Class |
|---|---|---|
| Auto-reconnect with log continuity | vehicle_repository_test ("drop mid-log → auto-reconnect, one CSV with markers") | verified |
| Alarms (thresholds + sound/vibration) | `obd_core` AlarmMonitor, `settings/alarm_settings.dart`, settings_repository | verified |
| Adapter self-test/grade | `obd_core/lib/src/elm/adapter_test.dart` (library), `vehicle/car_panel.dart` UI, computed_test | verified |
| Computed values (fuel rate, trip MPG, 0–60) | `obd_core/lib/src/computed`, computed_test | verified |
| Garage (multiple cars by VIN, offline) | garage_test, `features/vehicle` panels | verified |
| USB serial (Android OTG + desktop) | serial_ffi, usb services, CHANGELOG v0.1.8 | verified |
| Mode 06 (+ Mode 05 K-line) | `obd_core/lib/src/monitors`, mode_05_06_test | verified in code; tracked PROD-040.3 (merged via #32; tracker stale — see §6) |
| HUD mirror mode | `app/lib/ui/features/live/hud_view.dart` (+ live_view) | partial — present, **untracked in PROD records** |
| 8 card styles | `GaugeStyle` enum: arc, needle, digital, bar (4 — `ui/core/tokens.dart:4`) | **spec contradiction**: SPEC §6 defines exactly these 4; the P1 line's "8" matches neither §6 nor code — owner decision, no task filed |
| Picker quick sets (Essentials/Fuel & air/Temperatures/Clear) | `SettingsRepository.groups` (settings_repository.dart:100–103) + the picker's Clear chip (telemetry_picker.dart:90) | verified |
| Adapter-speed control in connect sheet | `transport_specs.dart` (line speeds offered, null = detect) + "USB / serial speed" field in connect_sheet.dart, remembered per adapter | verified |
| mDNS discovery for Link | no matches (mdns/bonjour/nsd) | **missing — untracked** |
| PDF health report | no export code (only .pdf source citations) | **missing — untracked** |
| CAN bus monitor via ATMA, frame analysis, DBC import | no matches (ATMA/dbc) | **missing — untracked**; check overlap with PROD-040.26–.34 (codex desktop CAN workspace) before filing |
| Diagnostics tabs (Vehicle/Readiness/Resets/Advanced→Terminal) | Terminal is its own page (0.1.19); readiness in codes | partial — **untracked** |
| Maintenance notifications | main.dart ("On-device maintenance notifications"), settings_view row | verified |
| Trip computer | `obd_core` (README + computed) | verified |

### P2 — design for, don't build

| Item | State |
|---|---|
| `tune_core` (msEnvelope, INI, MSQ, MLG, VE) | correctly absent (only obd_core + serial_ffi exist) — v0.2 |
| UDS multi-module scan (0x19/0x22) | merged via PR #32 (PROD-040.1/040.2 code on main: generic_scan_test, brand_pack_test, packs_uds_test) — tracker stale (§6) |
| Brand packs | PROD-040.2 merged; live-pack work open in #39/#44 (PROD-040.25/.25d) |
| Read-only coding viewer | PROD-040.23 BACKLOG (hardware-gated acceptance) |

### Hardware-blocked (never claimable from mocks — AGENTS.md §4.C)

PROD-040.5 (Ford MS-CAN/GM SW-CAN/ELM329 hardware), 040.10 (KW1281 physical ECU), 040.11–040.16
(adapter/vehicle access), 040.24 (owner car runs A5/CC), and the acceptance side of 040.20–040.23.
These stay BLOCKED with owner steps stated in their records.

## 6. Tracker reconciliation notes (main's tracker is stale vs merged PRs)

Found by this inventory; **the orchestrator (Repo Lead) reconciles statuses — not changed here**:

1. **PROD-030.1 / PROD-030.2** — records say REVIEW (Codex, draft PR #33), but PR #33 shows
   `merged_at 2026-12-12T18:43:35Z`. Code state on main should be verified against the record.
2. **PROD-040.1 / 040.2 / 040.3 / 040.4** — records say REVIEW (draft PR #32), but PR #32 shows
   `merged_at 2026-12-08T22:27:27Z`; their code is on main (generic_scan_test.dart, brand_pack_test.dart,
   mode_05_06_test.dart, kline_test.dart all present).
3. **PROD-040.17** — record says IMPLEMENTING; PR #36 merged 2026-12-14 (`093af9f8e`) and the record
   itself logs "Verification of merge head `4550880`" (518 obd_core tests, app 230). Code on main
   (isotp_sequence_test.dart, read_pid_all_test.dart present).
4. **PROD-040.18 / 040.19 / 060.1** — records say REVIEW (Claude); PR #37 merged 2026-12-14
   (`5e180058a`); CHANGELOG 0.1.19 on main documents all three with review fixes applied
   (250 app tests + 1 skipped at merge time).
5. **ID renumbering history** (do not reuse): PROD-040.5 → PROD-040.17 (ISO-TP work; Ford/GM took
   PROD-040.5 on 2026-12-11); PROD-040.17 → PROD-040.24 (TP2.0 real-car verification, 2026-12-14);
   PROD-040.1 → PROD-040.5 (2026-12-11).
6. **In-flight proposals**: codex branch adds PROD-040.25–.34 (+PROD-060.2/.3); #39/#44 add
   PROD-040.25/.25d. New child tasks in this PR therefore start at **PROD-040.40**, reserving
   .25–.39 for in-flight sessions.

## 7. Gaps → proposed child tasks

(Added to AGENTS.md §5 and both mirrors by this PR as minimal BACKLOG records; PROD-010 fleshes them
out with inputs/outputs/steps/acceptance. Duplicates against in-flight PROD-040.25–.34 checked: see
each record's overlap note.)

| New ID | Gap (SPEC) | Absence evidence (grep on main, 2026-12-15) | Notes |
|---|---|---|---|
| PROD-040.40 | mDNS discovery for Link (P1) | no mdns/bonjour/nsd matches in app/lib or packages | QR/token pairing only today |
| PROD-040.41 | PDF health report (P1) | no export code; `.pdf` appears only in fixture citations | |
| PROD-040.43 | CAN bus monitor via ATMA, frame analysis, DBC import (P1) | no ATMA/DBC matches | overlap check vs in-flight PROD-040.28/.29 first |

HUD mirror mode (`app/lib/ui/features/live/hud_view.dart`) exists but is untracked in PROD records;
reconcile at PROD-010 rather than filing duplicate work. Picker quick sets were considered (a
PROD-040.42 draft) but verified as already implemented — `SettingsRepository.groups` ('Essentials',
'Fuel & air', 'Temperatures') plus the picker's Clear chip — so no record was filed and **ID .42 stays
unused**. IDs .25–.39 are reserved for in-flight sessions (codex branch PROD-040.25–.34,
#39/#44 PROD-040.25/.25d).

## 8. Structural checks

- **Dependency cycles**: none found. Chain is linear: PROD-000 → PROD-010 → {PROD-020, PROD-030} →
  PROD-040.x children → PROD-050/060 → PROD-070/080/090 → PROD-100 → PROD-110. Hardware children
  (040.20–23) depend on 040.24 (owner run).
- **Duplicate tasks**: none found across main's tracker; in-flight branch IDs (.25–.34, 060.2/.3) are
  disjoint from new records (.40+).
- **README mirror**: the `PRODUCTION-ROADMAP` block in README.md matches AGENTS.md §2 item-for-item
  (same IDs, order and statuses) at baseline; this PR updates both identically.
- **Every approved requirement represented**: SPEC P0-1…P0-12 → §5 rows above; P1/P2 items → §5 rows
  and §7 gap records. Nothing in the spec is unmapped.

## 9. What the next agent can pick up without guessing

- Ready, unassigned, no hardware: PROD-010 (after this merges), PROD-010.1, PROD-020, PROD-030, and the
  new PROD-040.40+ gap records (spec first via PROD-010).
- Owned elsewhere (do not claim): all Codex/Claude records listed in §4 and the tracker.
- Hardware/owner-blocked: §5 hardware list + PROD-040.20–24 acceptance.
- CI caveat: PR checks are unreliable until the merge-ref issue clears (§3) — verify run health before
  trusting any MERGE_READY gate.