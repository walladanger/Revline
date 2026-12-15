# PROD-010 — Scope and acceptance reconciliation

Task: PROD-010 (AGENTS.md §5). Owner: Lead Programmer (OpenBot). Branch: `prod-010-scope`,
stacked on `prod-000-baseline-inventory` @ `8a5bf4d` (PR #45; merge #45 first). Base: `main` `227359fec`.
Date: 2026-12-15.
Inputs: `docs/SPEC.md` (approved v0.1, 2026-11-19), AGENTS.md tracker, PROD-000 inventory (PR #45),
PROD-020 baseline (PR #46), open issues #26/#30/#31/#34, open PRs #38–#44, `docs/CHANGELOG.md` (0.1.19).

## 1. Reconciliation — SPEC vs code vs tracker

### P0 (SPEC §5)
All 12 requirements map to code and automated tests (PROD-000 inventory §5, classifications there).
No contradictions found. Hardware acceptance stays with PROD-050/060 gates; hardware-blocked items
remain BLOCKED with owner steps (AGENTS.md §4.C).

### P1 — "Already in v0.1" (SPEC line 68): all verified present
| Item | Evidence |
|---|---|
| 5 full-screen Dash skins (GT, Twin bar, Pursuit LED, Sport sedan, Vector) | `app/lib/ui/features/dash` (dash_view.dart, dash_painters.dart); skin names in settings_repository.dart |
| Grouped, searchable "Choose telemetry" picker | `telemetry_picker.dart` (groups from SettingsRepository + search field) |
| Connect sheet Demo/BLE/Classic/Wi-Fi/USB tabs + protocol override | `connect_sheet.dart`; protocol_menu_test.dart |

### P1 — deferred from the 2nd screenshot batch (SPEC line 69)
| Item | State | Action |
|---|---|---|
| Picker quick sets (Essentials / Fuel & air / Temperatures / Clear) | **present** — `SettingsRepository.groups` (settings_repository.dart:100–103) + Clear chip (telemetry_picker.dart:90) | none; draft record PROD-040.42 withdrawn (inventory §7) |
| Adapter-speed control in connect sheet | **present** — `transport_specs.dart` (speeds offered, null = detect) + "USB / serial speed" field (connect_sheet.dart:370), remembered per adapter (last_adapter.dart) | none |
| Diagnostics tabs (Vehicle / Readiness / Resets / Advanced → Terminal) | **superseded by design**: phone bar Live·Codes·Vehicle·More + Terminal as its own page (0.1.19; owner request 2026-12-13, PROD-060.1 record); Readiness lives in Codes, resets in Service/Care | recorded deviation (§2.2); no task unless owner wants the tab layout back |
| CAN bus monitor via ATMA, frame analysis + DBC import | **missing** (no ATMA/DBC code) | PROD-040.43 (§6); reconcile with in-flight codex PROD-040.28/.29 first |

### P1 — list (SPEC line 71)
Auto-reconnect with log continuity ✓ (vehicle_repository_test) · mDNS discovery for Link →
**PROD-040.40** · adapter self-test/grade ✓ · alarms (thresholds + vibration) ✓ · HUD mirror mode —
**present, untracked** (`hud_view.dart`; reconcile at the next tracker pass, no duplicate work) ·
"8 card styles" — **contradiction, §2.1** · garage (multiple cars by VIN) ✓ (garage_test) ·
maintenance notifications ✓ · Mode 06 ✓ (PROD-040.3, merged via #32) · PDF health report →
**PROD-040.41** · USB serial ✓ (serial_ffi + CHANGELOG 0.1.8) · computed values (fuel rate, trip MPG,
0–60) ✓ (obd_core/lib/src/computed, computed_test).

### P2
`tune_core` correctly absent (v0.2). UDS multi-module scan + brand packs merged (PROD-040.1/.2 via
#32); read-only coding viewer = PROD-040.23 BACKLOG (hardware-gated acceptance). No contradictions.

## 2. Contradictions and owner decisions (flagged — not resolved unilaterally)

1. **"8 card styles" (SPEC P1) vs SPEC §6 vs code.** §6 (line 97) defines exactly four gauge styles —
   Arc, Needle, Digital, Bar — and `GaugeStyle` (ui/core/tokens.dart:4) has exactly those four. The P1
   line's "8" matches neither. **Owner decision needed:** (a) §6 + code are right → amend the SPEC P1
   line (wording fix, no code work), or (b) the intended 8 are something else (per-preset default
   mixes? LED-strip variants?) → enumerate and file a child task. Routed via Repo Lead to the owner.
   No task filed until decided.
2. **Diagnostics-tabs supersession.** The tab layout was replaced by owner-directed UI changes
   (0.1.19, phone bar + standalone Terminal). Recorded as an approved deviation; SPEC line can be
   marked superseded at the next spec revision. Low priority; no action until the owner says otherwise.
3. **Stale tracker statuses** (PROD-000 inventory §6: merged PRs #32/#33/#36/#37 vs REVIEW/
   IMPLEMENTING records). Orchestrator reconciliation by task ID — not a scope conflict; listed here
   so PROD-010's "contradictions" section is complete.

## 3. Open issues ↔ in-flight work (no duplicates; do not claim)

| Issue | Maps to | Owner |
|---|---|---|
| #26 PROD-100.1 Windows installer/portable verification | PR #40 (fix/prod-100-verify-and-reconcile) | Codex |
| #30 P0 eight-stage diagnostic connection screen | PR #41 (feat/prod-060.2) | in-flight session |
| #31 P0 native Vehicle Simulator workspace | PR #42 (feat/prod-060.3) | in-flight session |
| #34 PROD-100.2 centralize CI build versioning | Codex branch (TESTING) | Codex |

Open PRs #38/#39/#43/#44 belong to Codex/Claude sessions — not claimed here.

## 4. Non-goals (SPEC §3 + AGENTS.md §4) — reaffirmed

- Standalone-ECU tuning (Speeduino/rusEFI INI/MSQ/burn) — v0.2 `tune_core` only.
- Manufacturer UDS coding/adaptation writes — only behind verified procedures + write gates (PROD-040.23).
- SFD/SGW unlocks, immobiliser, odometer edits, emissions-defeat tuning — **never**; detect and explain.
- Cloud accounts/sync — local-first, LAN Link only.
- No vehicle-connected or destructive test without owner authorization and safe conditions;
  hardware-blocked items (PROD-040.5, .10–.16, .24, acceptance of .20–.23, PROD-110) stay BLOCKED
  with owner steps.

## 5. Security / data-loss blocker sweep (PROD-010 checklist priority)

- Link: token-checked (P0-10 acceptance; app_smoke_test). No cloud path exists.
- Redaction: debug export + scan captures share one redaction path (redact_test; 0.1.19 changelog).
- Vehicle-changing writes: code clear double-confirmation (just_works_test); TP2.0 clear
  (PROD-040.21) behind ignition/engine/battery gates + verified procedure; coding viewer read-first.
- Result: **no new data-loss or security blockers found** beyond the ScanRecorder prune defect already
  fixed in PROD-020 (76f5aee — Windows capture cap silently disabled). Dependency/license review is
  PROD-070's gate and is sequenced after functional work, per the tracker.

## 6. Fleshed-out child records (mirrored compactly in AGENTS.md §5)

### PROD-040.40 — mDNS discovery for desktop Link pairing
- **Inputs**: SPEC P1 "mDNS discovery for Link"; existing Link stack (`app/lib/ui/features/link`,
  `link_repository.dart`, desktop WS server + QR + token).
- **Outputs**: desktop advertises and phone discovers the Link endpoint on the LAN; pairing without
  manual QR/IP entry; token check unchanged.
- **Behavior/files**: advertise + browse via platform mDNS (`NetworkAddresses`/`NSD` in dart:io on
  desktop/Android; iOS needs a Bonjour/ESPKit-class plugin — licence must be in the SPEC §7 allowed
  list: MIT/BSD/Apache-2.0); UI entry in the connect sheet; testable behind a stub service.
- **Steps**: (1) capability survey + plugin licence check; (2) discovery service with test stub;
  (3) connect-sheet entry; (4) loopback integration test (CI-safe); (5) owner-LAN hardware acceptance.
- **Acceptance**: phone discovers the desktop on the same Wi-Fi and completes a token-checked stream
  without QR. CI evidence: loopback test. Hardware evidence: owner-gated (never from mocks, §4.C).
- **Dependencies**: PROD-010 (scope); PROD-050 integration verification is the acceptance gate, not a dependency (avoids the .40→050→040 cycle). **Risks**: iOS multicast entitlements; plugin licence.
  **Rollback**: revert the branch; the QR flow is untouched.

### PROD-040.41 — PDF health report export
- **Inputs**: SPEC P1 "PDF health report"; existing data: codes + descriptions, readiness, care
  schedule/items, computed values, recent drives, adapter/protocol info (vehicle_repository, care,
  drive_library).
- **Outputs**: one exportable/shareable PDF: vehicle health summary (codes, readiness, care status,
  recent-drive summary), redaction consistent with the debug export.
- **Behavior/files**: new export service (printing/PDF library — licence check against SPEC §7), UI
  entry from Codes or Drives, share via existing share_plus path.
- **Steps**: (1) library choice + licence check; (2) report model over existing repositories (no new
  data sources); (3) render + share sheet; (4) content/redaction tests (fixture-based); (5) layout
  review on phone + desktop.
- **Acceptance**: PDF contains all sections with supported/unsupported marked, redaction applied,
  share smoke on Android + desktop.
- **Dependencies**: PROD-010 (scope); PROD-060 UI verification is the acceptance gate, not a
  dependency (avoids the .41→060→040 cycle). **Risks**: plugin licence; cross-platform layout
  drift. **Rollback**: revert.

### PROD-040.43 — CAN bus monitor: ATMA capture, frame analysis, DBC import
- **Inputs**: SPEC P1 deferred line ("CAN bus monitor via ATMA, frame analysis + DBC import");
  in-flight codex PROD-040.28 (desktop offline CAN trace analysis — TESTING) and PROD-040.29
  (supported CAN collection — BACKLOG) on `codex/desktop-first-can-workspace`.
- **Outputs**: live CAN frame monitor, decode against user-supplied DBC, capture → analysis.
  **Acceptance is deliberately TBD until the reconciliation step** — scope must not duplicate .28/.29.
- **Steps**: (1) reconcile scope with the .28/.29 owner + Repo Lead; (2) design note under
  `docs/superpowers/specs`; (3) implement per the reconciled scope; (4) fixture-based tests (recorded
  frames, no hardware in CI); (5) hardware verification gate (owner).
- **Dependencies**: this reconciliation (done by this record); .28/.29 outcomes. **Risks**: duplicate
  work; DBC files are user-supplied only (licensing). **Rollback**: revert.

## 7. Sequencing and ready list

- **Ready now** (unassigned, no hardware): PROD-030 (its deps PROD-010/020 are in review), the
  software portions of PROD-050/060 gates, PROD-070, PROD-080, PROD-090 (QA), PROD-040.40/.41.
  PROD-040.43 waits on reconciliation (§6).
- **Owner decisions**: §2.1 (card-style count), §2.2 (tabs supersession — confirm), tracker
  reconciliation of merged records (§2.3).
- **Hardware/owner-blocked**: PROD-040.5, .10–.16, .20–.24 acceptance, PROD-110 (unchanged).
- **Do not claim**: all Codex/Claude in-flight records and PRs (§3).

## 8. Acceptance self-check

Every SPEC P0/P1/P2 item is now: verified present in code, tracked by a child record (fleshed out
above), superseded by an owner-directed deviation (§2.2), or pending a flagged owner decision (§2.1).
No unspecified required behavior and no unresolved release-blocking scope ambiguity remains — the two
flagged items are owner decisions routed through the Repo Lead, not agent-side ambiguity.