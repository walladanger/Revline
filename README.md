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
- [ ] PROD-000 — Establish baseline and inventory existing requirements — REVIEW (OpenBot)
- [ ] PROD-010 — Reconcile approved scope, dependencies and acceptance criteria — REVIEW (OpenBot)
- [ ] PROD-010.1 — Track remaining diagnostic research opportunities — REVIEW (OpenBot)
- [ ] PROD-020 — Verify reproducible build, lint and automated test baseline — REVIEW (OpenBot)
- [ ] PROD-030 — Verify core architecture, interfaces and failure handling — REVIEW (OpenBot)
- [ ] PROD-030.1 — Recover ELM prompt after timeout — REVIEW (Codex)
- [ ] PROD-030.2 — Validate complete ISO-TP responses — REVIEW (Codex)
- [ ] PROD-040 — Implement/repair outstanding functional requirements in individual task records — IMPLEMENTING
- [ ] PROD-040.1 — Brand-agnostic UDS module scan (no per-make address table) — REVIEW
- [ ] PROD-040.2 — Pack-driven brand UDS profile (modules, DTC chain, ident/live DIDs) — REVIEW
- [ ] PROD-040.3 — Mode 06 (CAN + K-line) and Mode 05 read-only support — REVIEW
- [ ] PROD-040.4 — K-line scan tries ISO 14230-2 fast init before the 5-baud wake — REVIEW
- [ ] PROD-040.5 — Add Ford MS-CAN, GM SW-CAN and ELM329 protocol support — BLOCKED (Codex, hardware verification)
- [ ] PROD-040.10 — Read live KW1281 measuring blocks over KKL — BLOCKED (Codex)
- [ ] PROD-040.11 — Identify one Ford MS-CAN module — BLOCKED (unassigned)
- [ ] PROD-040.12 — Identify one GM SW-CAN module — BLOCKED (unassigned)
- [ ] PROD-040.13 — Verify legacy Ross-Tech HEX-USB wake-up — BLOCKED (unassigned)
- [ ] PROD-040.14 — Verify VasyaDiagnost wake-up — BLOCKED (unassigned)
- [ ] PROD-040.15 — Pilot read-only BMW and MINI diagnostics — BLOCKED (unassigned)
- [ ] PROD-040.16 — Pilot preOBD custom telemetry — BLOCKED (unassigned)
- [ ] PROD-040.17 — ISO-TP sequence checks and per-ECU PID reads (ported from obd2_kit) — IMPLEMENTING
- [ ] PROD-040.24 — Verify the TP2.0 read-only module scan on a real car (A5, then CC) — BLOCKED (owner hardware run)
- [ ] PROD-040.18 — TP2.0 scan & record in Settings → Debugging & logging — REVIEW (Claude)
- [ ] PROD-040.19 — Settings → Debugging & logging page (debug log, diagnostics, terminal, recording) — REVIEW (Claude)
- [ ] PROD-040.20 — TP2.0 live data: KWP2000 measuring blocks (`21 xx`) — BACKLOG (unassigned)
- [ ] PROD-040.21 — Clear fault memory over TP2.0 (KWP `14`), gated write — BACKLOG (unassigned)
- [ ] PROD-040.22 — TP2.0 service functions (CC parking brake 0x19, battery regulation 0x33) — BACKLOG (unassigned)
- [ ] PROD-040.23 — TP2.0 adaptations and coding — BACKLOG (unassigned)
- [ ] PROD-040.25 - Discover Mode 09 information types by ECU - TESTING (Codex)
- [ ] PROD-040.26 - Add configurable alarm activation delay - TESTING (Codex)
- [ ] PROD-040.27 - Add KW1281 pilot decoding regression tests - TESTING (Codex)
- [ ] PROD-040.28 - Review desktop offline CAN trace analysis - TESTING (Codex)
- [ ] PROD-040.29 - Add supported CAN collection and active diagnostic capabilities - BACKLOG
- [ ] PROD-040.30 - Transfer phone captures and connect a live desktop link - BACKLOG
- [ ] PROD-040.31 - Add optional automatic drive recording and home sync - BACKLOG
- [ ] PROD-040.32 - Track performance upgrades and maintenance advice - BACKLOG
- [ ] PROD-040.33 - Evaluate separate SmolAgent integration after desktop work - BACKLOG
- [ ] PROD-040.34 - Expand verified reference data and ECU fixtures - BACKLOG
- [ ] PROD-040.35 — VAG live values from an OBDb-derived pack (bit-level pack rows, per-module `22` reads, converter) — REVIEW (Claude)
- [ ] PROD-040.35.1 — App: Live → Pack tab shows values from an installed pack (per-group Read, NRC texts); converter writes installable `.pack` with `--wmi` — REVIEW (Claude)
- [ ] PROD-040.40 — mDNS discovery for desktop Link pairing (P1 gap) — BACKLOG (unassigned)
- [ ] PROD-040.41 — PDF health report export (P1 gap) — BACKLOG (unassigned)
- [ ] PROD-040.43 — CAN bus monitor: ATMA capture, frame analysis, DBC import (P1 gap) — BACKLOG (unassigned)
- [ ] PROD-040.44 — 29-bit CAN module scan (normal-fixed 18DA<ecu>F1, Honda first) — REVIEW (Claude; owner Honda car check pending)
- [ ] PROD-040.45 — Add nullable min/max to BrandLivePid (match DataObjectSpec) — BACKLOG (unassigned)
- [ ] PROD-040.46 — Live-data screen for pack values (BrandLivePid/UdsProfile) — BACKLOG (unassigned)
- [ ] PROD-040.47 — Recording quality, adapter benchmark and recording settings page — REVIEW (Claude)
- [ ] PROD-050 - Verify integrations, persistence, compatibility and recovery - REVIEW (OpenBot)
- [ ] PROD-060 - Verify UI/UX and supported platform behavior - REVIEW (OpenBot)
- [ ] PROD-060.4 - Accessibility audit and semantics pass - BACKLOG (unassigned)
- [ ] PROD-060.5 - Golden-screenshot comparison in CI - BACKLOG (unassigned)
- [ ] PROD-060.2 - Shared signal overview inspired by muki01 dashboard - TESTING (Codex)
- [ ] PROD-060.3 - Unified desktop CAN workspace - TESTING (Codex)
- [ ] PROD-060.1 — Phone bar: Care folded into Vehicle, ← back button and phone back history — REVIEW (Claude)
- [ ] PROD-060.8 — Live eight-stage diagnostic connection screen driven by actual ECU handshake — REVIEW (Lead Programmer)
- [ ] PROD-060.9 — Native Vehicle Simulator workspace inside Revline desktop — REVIEW (Lead Programmer)
- [ ] PROD-060.6 — Garage car card: car picture banner (photo or line drawing) with the name over it — IMPLEMENTING (Claude)
- [ ] PROD-060.7 — Garage car card: controls moved off the car picture — REVIEW (Claude)
- [ ] PROD-070 - Complete security, privacy, dependency and license review - REVIEW (OpenBot)
- [ ] PROD-080 — Measure performance, resource usage and regressions — BACKLOG
- [ ] PROD-090 — Independent end-to-end QA and acceptance — BACKLOG
- [ ] PROD-100 — Verify packaging, upgrade, rollback and release readiness — BACKLOG
  - [x] PROD-100.1 — Verify Windows installer and portable launch — DONE
  - [x] PROD-100.2 — Centralize Revline CI build versioning — DONE
  - [ ] PROD-100.3 — Windows code signing and Microsoft Defender Security Intelligence submission — BACKLOG (unassigned, external/owner action)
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

## ELM327 / ELM329 and CAN

In **Connect → Setup & adapter options → Protocol**, leave **Detect** selected for standard OBD-II. For HS-CAN, choose the vehicle’s ISO 15765-4 speed (500 or 250 kbit/s) and CAN ID size. ELM327-compatible adapters can use the existing BLE, Classic Bluetooth, Wi-Fi and serial connections where the platform and adapter support them. ELM329 is a CAN interpreter and adds user slots D–F for Terminal sessions. Legacy J1850, ISO 9141 and KWP require an adapter that implements those buses.

| Secondary bus | Adapter option |
|---|---|
| Ford MS-CAN, 125 kbit/s | **Auto switch** for an ST-command adapter with an MS-CAN channel, such as OBDLink EX or MX+. **Manual switch** for an ELM-compatible adapter that accepts Protocol B settings and routes CAN to pins 3 and 11. |
| GM low-speed GMLAN, 33.3 kbit/s | **Auto switch** for an ST-command adapter with an SW-CAN channel, such as OBDLink MX+. **Wired SW-CAN** for an ELM-compatible adapter with a single-wire CAN transceiver on pin 1 that accepts Protocol B settings. |

Select the profile and open **Terminal** for directed requests. Revline remembers the selection for reconnect. These profiles configure the adapter and leave the standard OBD-II polling off. The vehicle’s module addresses and manufacturer-specific definitions are needed for automated scans and decoded data. Compatibility depends on the adapter’s transceivers, wiring and firmware, especially for clones.

References: [Elm Electronics ELM327 datasheet](https://www.elmelectronics.com/wp-content/uploads/2017/01/ELM327DS.pdf), [ELM329 datasheet](https://www.alldatasheet.pl/html-pdf/457542/ELM/ELM329/1233/21/ELM329.html), [OBDLink protocol reference](https://www.scantool.net/scantool/downloads/98/stn11xx21xx_frpm-c.pdf), [OBDLink hardware matrix](https://support.obdlink.com/support/solutions/articles/43000713351).

## KW1281 Live Measurements pilot

After a K-line cable scan, expand the engine module (address 01) if it reports part 030-906-032E. **Live Measurements** reopens that cable and reads group 002. Closing the dialog releases the cable. The app shows unknown formats as raw bytes and missing data as unavailable. The pilot has simulated coverage and awaits physical comparison with a reference scanner.

## Vehicle Simulator (desktop)

Revline’s desktop sidebar includes a permanent **Simulator** workspace inside the existing app shell — no separate app, window or installer. It uses the same theme tokens, cards, glass bars and the #30 eight-stage connection checklist. A synthetic session persists across navigation with a visible shell status strip and stop control, and shuts down safely when Revline exits.

- **Synthetic only:** the initial `2014 VW CC 2.0T` profile is explicitly synthetic and not hardware-verified. Edit profiles, ECU module availability/PIDs, live sensors, ignition/voltage, DTC/freeze-frame scenarios and scripted faults (timeout, malformed, NO DATA, disconnect, unsupported command, multi-frame).
- **Shared deterministic core:** `packages/obd_core` drives the desktop UI, in-process transport and headless tests, with an ELM-compatible command/response emulator, repeatable seed, scenario JSON import/export, scenario runner, results export, reset and emergency stop.
- **All 12 sections:** Overview, Vehicle Profiles, ECU Modules, Live Sensors, Fault Injection, Adapter Emulator, Network Server, Connection Tests, Command Console, Test Automation, Session History and Settings, plus a real TX/RX console and timestamped #30 stage events.
- **LAN TCP endpoint:** opt-in Network Server for physical Android Revline testing on the same private network, loopback `127.0.0.1` default, one client by default, explicit LAN exposure warning for non-loopback private addresses and rejection of public/WAN/all-interface binds. It never forwards to a physical vehicle or writes to real hardware. On Android use Connect → Wi-Fi with the shown address/port; the endpoint identifies as `ELM327 v2.2 SIMULATOR` and the connection is labelled SIMULATED.

Local evidence (2026-12-14): core `dart analyze` clean, `dart test` 547 passed; app `flutter analyze` clean, `flutter test --exclude-tags shots` 273 passed (3 skipped). Local Windows build was blocked before compilation by Flutter plugin symlink support (Developer Mode unavailable); CI Builds will verify the normal Windows build. Independent review, CI/Windows build and physical Android validation remain pending.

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
