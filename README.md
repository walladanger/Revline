# Revline

<p align="center">
  <img src="https://img.shields.io/badge/version-0.1.18-6c8cff?style=for-the-badge" alt="version">
  <img src="https://img.shields.io/badge/flutter-3.50.1-45d1fd?style=for-the-badge&logo=flutter&logoColor=white" alt="flutter">
  <img src="https://img.shields.io/badge/dart-3-0175c2?style=for-the-badge&logo=dart&logoColor=white" alt="dart">
  <img src="https://img.shields.io/badge/platforms-Android%20·%20iOS%20·%20Windows%20·%20macOS%20·%20Linux-23272f?style=for-the-badge" alt="platforms">
  <img src="https://img.shields.io/badge/license-MIT-3da639?style=for-the-badge" alt="license">
</p>

> **OBD super app.** Local-first OBD-II scanner for Android, iOS and desktop (Windows / macOS / Linux), built with Flutter. Clean-room code: formulas from SAE J1979, protocol from the ELM327 datasheet.

---

## Production roadmap — mandatory agent workflow

**All agents must read [AGENTS.md — Production operating standard and live tracker](AGENTS.md) before starting work.** Claim a task ID, follow its detailed implementation/test/verification checklist, commit and push each meaningful checkpoint, update the tracker and hand over the exact remote revision. No task is complete until verified and integrated. This visible list mirrors the canonical tracker; existing functionality is not assumed incomplete simply because its verification gate is open.

<!-- PRODUCTION-ROADMAP:START -->
- [ ] PROD-000 — Establish baseline and inventory existing requirements — READY
- [ ] PROD-010 — Reconcile approved scope, dependencies and acceptance criteria — BACKLOG
- [ ] PROD-010.1 — Track remaining diagnostic research opportunities — BACKLOG (unassigned)
- [ ] PROD-020 — Verify reproducible build, lint and automated test baseline — BACKLOG
- [ ] PROD-030 — Verify core architecture, interfaces and failure handling — BACKLOG
- [ ] PROD-030.1 — Recover ELM prompt after timeout — REVIEW (Codex)
- [ ] PROD-030.2 — Validate complete ISO-TP responses — REVIEW (Codex)
- [ ] PROD-040 — Implement/repair outstanding functional requirements in individual task records — IMPLEMENTING
- [ ] PROD-040.1 — Brand-agnostic UDS module scan (no per-make address table) — REVIEW
- [ ] PROD-040.2 — Pack-driven brand UDS profile (modules, DTC chain, ident/live DIDs) — REVIEW
- [ ] PROD-040.3 — Mode 06 (CAN + K-line) and Mode 05 read-only support — REVIEW
- [ ] PROD-040.4 — K-line scan tries ISO 14230-2 fast init before the 5-baud wake — REVIEW
- [ ] PROD-040.10 — Read live KW1281 measuring blocks over KKL — BLOCKED (Codex)
- [ ] PROD-040.11 — Identify one Ford MS-CAN module — BLOCKED (unassigned)
- [ ] PROD-040.12 — Identify one GM SW-CAN module — BLOCKED (unassigned)
- [ ] PROD-040.13 — Verify legacy Ross-Tech HEX-USB wake-up — BLOCKED (unassigned)
- [ ] PROD-040.14 — Verify VasyaDiagnost wake-up — BLOCKED (unassigned)
- [ ] PROD-040.15 — Pilot read-only BMW and MINI diagnostics — BLOCKED (unassigned)
- [ ] PROD-040.16 — Pilot preOBD custom telemetry — BLOCKED (unassigned)
- [ ] PROD-050 — Verify integrations, persistence, compatibility and recovery — BACKLOG
- [ ] PROD-060 — Verify UI/UX and supported platform behavior — BACKLOG
- [ ] PROD-070 — Complete security, privacy, dependency and license review — BACKLOG
- [ ] PROD-080 — Measure performance, resource usage and regressions — BACKLOG
- [ ] PROD-090 — Independent end-to-end QA and acceptance — BACKLOG
- [ ] PROD-100 — Verify packaging, upgrade, rollback and release readiness — BACKLOG
- [ ] PROD-110 — Owner-authorized release and operational handover — BACKLOG
<!-- PRODUCTION-ROADMAP:END -->

[Open detailed task records, acceptance criteria and handover instructions](AGENTS.md#5-detailed-task-records--required-format).

---

## Repository

| Package | What it is | Tests |
|---|---|---|
| `packages/obd_core/` | Pure Dart — ELM327 session, ISO-TP parser, PID table, DTCs, VIN, Care maths, trip computer, alarms, self-test, demo ELM327, TP2.0 / K-line, native-dongle client | `dart test` |
| `packages/serial_ffi/` | Pure Dart (dart:ffi) serial ports — Windows COM (USB + Bluetooth), Linux tty, macOS cu.* | `dart test` |
| `app/` | Flutter app (MVVM + provider) | `flutter test` |

Docs: `docs/SPEC.md`, `docs/CHANGELOG.md`, `docs/session-format.md`, `docs/research/`.

## Features

- **Connect** — Bluetooth LE / Classic, USB (OTG + desktop serial), Wi-Fi, demo car; remembers the last adapter and reconnects automatically.
- **Live data** — gauges, alarms, trip computer, recording to `.revline` (plus CSV).
- **Garage** — every car you own, readable offline (service, codes, readiness, drives).
- **Codes** — read, clear, freeze frame, readiness monitors.
- **Module scan** — read-only UDS, TP2.0 and K-line (KKL 409.1) for VW-group cars.
- **Service functions** — oil/inspection reset, EPB, battery registration, throttle adaptation (gated, verified packs only).
- **Data packs** — per-make databases installed by link or file, picked from the VIN.
- **Debug log** — on from launch, with Settings → Data → Debug log and redacted export.

## KW1281 Live Measurements pilot

After a K-line cable scan, expand the engine module (address 01) if it reports part 030-906-032E. **Live Measurements** reopens that cable and reads group 002. Closing the dialog releases the cable. The app shows unknown formats as raw bytes and missing data as unavailable. The pilot has simulated coverage and awaits physical comparison with a reference scanner.

## Recorded drives

*Record* on the phone writes `revline_YYYYMMDD_HHMMSS.revline` (plus a CSV). Share it to the PC and drop it on the desktop *Drives* page to chart it, see its codes and readiness, and compare drives.

## Building

- **Android:** compileSdk 37, targetSdk 36, minSdk 24.
- **CI:** GitHub → Actions → **Builds** → *Run workflow* (Windows zip, Linux tar.gz, Android APK; tick macOS for a zipped `.app`).
- **Local:** `flutter build windows` / `linux` / `macos` in `app/`. iOS / macOS need a Mac (or the macOS CI runner).

## Android signing

Every APK is signed with one permanent release key, so updates install over the old version and keep its data. Create the key once with `tools/make-signing-key.cmd` (never overwrites, backs up, sets the repo secrets). With secrets set, *Builds* signs and verifies against `REVLINE_CERT_SHA256`; without them, a hand-started run builds a debug-key test APK. Keep the key safe — losing it means the next install wipes the app.

## Licence

MIT (see `LICENSE`). DM Sans font: SIL OFL. Dependencies are MIT, BSD or Apache-2.0, listed under Settings → Licences.
