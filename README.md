Here's a polished README for the repo landing page, matching the style of the pre-release note (banner, badges, clean sections, no icons).

---

```markdown
# Revline

<p align="center">
  <img src="https://img.shields.io/badge/version-0.1.14--logs.1-6c8cff?style=for-the-badge" alt="version">
  <img src="https://img.shields.io/badge/flutter-3.50.1-45d1fd?style=for-the-badge&logo=flutter&logoColor=white" alt="flutter">
  <img src="https://img.shields.io/badge/dart-3-0175c2?style=for-the-badge&logo=dart&logoColor=white" alt="dart">
  <img src="https://img.shields.io/badge/platforms-Android%20·%20iOS%20·%20Windows%20·%20macOS%20·%20Linux-23272f?style=for-the-badge" alt="platforms">
  <img src="https://img.shields.io/badge/license-MIT-3da639?style=for-the-badge" alt="license">
</p>

> **OBD super app.** Local-first OBD-II scanner for Android, iOS and desktop (Windows / macOS / Linux), built with Flutter. Clean-room code: formulas from SAE J1979, protocol from the ELM327 datasheet.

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
- **CI:** GitHub → Actions → **Builds** → *Run workflow* (Windows zip, Linux tar.gz, Android APK; tick macOS for a zipped `.app`).
- **Local:** `flutter build windows` / `linux` / `macos` in `app/`. iOS / macOS need a Mac (or the macOS CI runner).

## Android signing

Every APK is signed with one permanent release key, so updates install over the old version and keep its data. Create the key once with `tools/make-signing-key.cmd` (never overwrites, backs up, sets the repo secrets). With secrets set, *Builds* signs and verifies against `REVLINE_CERT_SHA256`; without them, a hand-started run builds a debug-key test APK. Keep the key safe — losing it means the next install wipes the app.

## Licence

MIT (see `LICENSE`). DM Sans font: SIL OFL. Dependencies are MIT, BSD or Apache-2.0, listed under Settings → Licences.
```

---

Want me to write this directly to `README.md` (replacing the current one), or keep it in chat? I can also add a real logo/banner image slot at the top if you have one, and wire up CI/build-status badges if you make the repo public.
