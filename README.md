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
- [ ] PROD-020 — Verify reproducible build, lint and automated test baseline — BACKLOG
- [ ] PROD-030 — Verify core architecture, interfaces and failure handling — BACKLOG
- [ ] PROD-040 — Implement/repair outstanding functional requirements in individual task records — IMPLEMENTING
- [ ] PROD-040.1 — Brand-agnostic UDS module scan (no per-make address table) — REVIEW
- [ ] PROD-040.2 — Pack-driven brand UDS profile (modules, DTC chain, ident/live DIDs) — REVIEW
- [ ] PROD-040.3 — Mode 06 (CAN + K-line) and Mode 05 read-only support — REVIEW
- [ ] PROD-040.4 — K-line scan tries ISO 14230-2 fast init before the 5-baud wake — REVIEW
- [ ] PROD-050 — Verify integrations, persistence, compatibility and recovery — BACKLOG
- [ ] PROD-060 — Verify UI/UX and supported platform behavior — BACKLOG
- [ ] PROD-070 — Complete security, privacy, dependency and license review — BACKLOG
- [ ] PROD-080 — Measure performance, resource usage and regressions — BACKLOG
- [ ] PROD-090 — Independent end-to-end QA and acceptance — BACKLOG
- [ ] PROD-100 — Verify packaging, upgrade, rollback and release readiness — BACKLOG
  - [ ] PROD-100.1 — Verify Windows installer and portable launch — IMPLEMENTING (Codex)
  - [ ] PROD-100.2 — Centralize Revline CI build versioning — TESTING (Codex)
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

## Recorded drives

*Record* on the phone writes `revline_YYYYMMDD_HHMMSS.revline` (plus a CSV). Share it to the PC and drop it on the desktop *Drives* page to chart it, see its codes and readiness, and compare drives.

## Building

- **Android:** compileSdk 37, targetSdk 36, minSdk 24.
- **CI:** GitHub → Actions → **Builds** → *Run workflow* (Windows installer and portable ZIP, Linux tar.gz, Android APK; tick macOS for a zipped `.app`).
- **Local:** `flutter build windows` / `linux` / `macos` in `app/`. iOS / macOS need a Mac (or the macOS CI runner).

### CI build versions

The version core in `app/pubspec.yaml` is the release version. Update it when preparing the next stable release and use a matching `vMAJOR.MINOR.PATCH` tag. CI keeps the source version intact and labels downloads `MAJOR.MINOR.PATCH+BUILD.gh.RUN_ID.ATTEMPT`. The GitHub run ID and attempt identify the build when reporting a package or Defender issue. Use **Re-run all jobs** for a fresh attempt across platforms.

Builds checks the version in each package before uploading it. Android stores the build number as its version code. Builds and Create APK share a time-based sequence so a later signed APK can upgrade an earlier one. Builds within the same ten-second interval can share that number and still have distinct artifact labels. macOS encodes that number in its three-part bundle version. Windows shows the complete label in the EXE properties and stores the build number modulo 65,536 in the fixed numeric version field. Linux stores the complete label in the ELF `.revline.version` section.

### Windows downloads

- **Install:** Download `Revline-windows-setup-<build>` from the run’s **Artifacts** section, extract the ZIP, and run `Revline-Setup-<version>.exe`. Open **Revline** from the Start menu after setup finishes.
- **Portable:** Download `Revline-windows-x64-<build>`, extract the entire ZIP, and open `revline.exe` in the extracted folder. Keep the DLLs and `data` folder beside it. Older workflow runs wrap the portable ZIP in an additional ZIP, so extract both layers for those builds.
- Windows workflow artifacts are unsigned. If Windows blocks the download or launch, check **Windows Security → Protection history** and record the exact message. If Setup opens and reports an installation error, rerun the installer with `/LOG` to collect the Inno Setup log.

## Android signing

Every APK is signed with one permanent release key, so updates install over the old version and keep its data. Create the key once with `tools/make-signing-key.cmd` (never overwrites, backs up, sets the repo secrets). With secrets set, *Builds* signs and verifies against `REVLINE_CERT_SHA256`; without them, a hand-started run builds a debug-key test APK. Keep the key safe — losing it means the next install wipes the app.

## Licence

MIT (see `LICENSE`). DM Sans font: SIL OFL. Dependencies are MIT, BSD or Apache-2.0, listed under Settings → Licences.
