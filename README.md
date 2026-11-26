# Revline

OBD super app. Local-first OBD-II scanner for Android, iOS and desktop (Windows / macOS / Linux), built with Flutter. Clean-room code: formulas from SAE J1979, protocol from the ELM327 datasheet.

- `packages/obd_core/` — pure Dart: ELM327 session, ISO-TP parser, PID table, DTCs, VIN, Care schedule maths, trip computer, alarms, adapter self-test, demo ELM327 emulator. `dart test`
- `app/` — Flutter app (MVVM + provider). `flutter test`, `flutter build apk --release`
- `docs/SPEC.md`, `docs/CHANGELOG.md`, `docs/research/` — product spec, release notes, research studies

Android: compileSdk 37 (needed by flutter_local_notifications 23), targetSdk 36, minSdk 24.
iOS / macOS builds need a Mac (or a macOS CI runner).

Licence: MIT (see `LICENSE`). Bundled DM Sans font: SIL Open Font License (`app/assets/fonts/DMSans-OFL.txt`).
