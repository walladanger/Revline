# PROD-060 — UI and platform acceptance (local-evidence pass)

Task: PROD-060 (AGENTS.md §5). Owner: Lead Programmer (OpenBot). Branch: `prod-060-ui`, stacked
(merge #45 → #47 → #48 → #49 → #50 → #51 → this). Base: `main` `80ede1f`. Date: 2026-12-15.
Dependency PROD-040 is IMPLEMENTING, so this pass maps journeys/targets and verifies what local
evidence allows; device-matrix runs remain owner/CI-gated. No code changed.

## 1. Platform matrix (verified targets)

| Target | State | Local evidence |
|---|---|---|
| Android (phone) | Primary target; transports BLE/SPP/USB-OTG | App suite green on host (248 pass + 3 skip, PROD-020); on-device runs owner-gated. |
| Windows desktop | Supported (serial via `serial_ffi`, Link server, Drives) | `flutter analyze` clean; build locally blocked by the Windows Developer Mode symlink constraint (PROD-020 evidence doc) — CI builds instead. |
| Linux / macOS desktop | Supported dirs exist (`app/linux`, `app/macos`); CI Builds covers Linux | analyze clean; device runs owner/CI-gated. |
| Web preview | Stubs only (`*_stub.dart` typed `UnsupportedError`); packs/drives/capture disabled there | app suite green incl. stub paths. |
| iOS | `app/ios` dir exists; not a verified release target in CHANGELOG/CI | Recorded as unverified — owner decision whether to support in v0.1. |

## 2. User journeys → status

Journeys from SPEC §4 (connect → live → codes → care → drives → Link → settings) are exercised by
the app suite (`app_smoke_test`, `just_works_test`, `vehicle_repository_test`, picker/telemetry,
connect sheet incl. protocol menu and speed detection). UI-affecting in-flight work is tracked, not
duplicated: PROD-060.1 phone bar (Claude, REVIEW), PROD-060.2 shared signal overview (Codex,
TESTING), PROD-060.3 unified desktop CAN workspace (Codex, TESTING). Diagnostics-tabs layout was
superseded by the 0.1.19 owner-directed UI (PROD-010 scope doc §2.2).

## 3. States, responsive layout, screenshots

- Loading/empty/error states: connect sheet shows detection states; live cards show `--` until data
  (P0-4 acceptance); errors surface via `ElmException` handling and the log; verified by suite.
- Screenshot goldens: 97 PNGs in `app/test/shots/`; CI deliberately runs
  `flutter test --exclude-tags shots` ("screenshots are captures, not checks" — builds.yml:95–102).
  Golden *comparison* is not enforced anywhere — split out as PROD-060.5 (BACKLOG, owner decision on
  baselines + runner policy).
- Accessibility: `Semantics`/tooltip usage exists in 15 lib files (e.g. `shell.dart:952`,
  `rec_pill.dart:200`); **no full accessibility audit performed** — split out as PROD-060.4.

## 4. Gaps split out (per Lead instruction; child records added to AGENTS.md §5)

1. **PROD-060.4 — Accessibility audit and semantics pass**: screen-reader labels, contrast, touch
   target sizes across phone bar + live + codes; owner decision on WCAG level.
2. **PROD-060.5 — Golden-screenshot comparison in CI** (optional): enforce `app/test/shots` diffs on
   a stable runner; owner decision (needs accepted baseline images + runner policy).
   Both records are BACKLOG (unassigned); IDs .4/.5 chosen free of the reserved .25–.39 and existing
   .1–.3 ranges.

## 5. Verdict

- Journey map, platform matrix, states/screenshot policy: **mapped and locally verified** (§1–§3).
- Remaining: on-device matrix (owner hardware), Windows/Linux/macOS CI artifact inspection (blocked
  by the repo-wide PR CI startup_failure + user merge policy), accessibility audit and golden
  comparison (child records §4), PROD-040 completion. Status: REVIEW (OpenBot) with the gated
  remainder listed.