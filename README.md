# Revline

OBD super app. Local-first OBD-II scanner for Android, iOS and desktop (Windows / macOS / Linux), built with Flutter. Clean-room code: formulas from SAE J1979, protocol from the ELM327 datasheet.

- `packages/obd_core/` — pure Dart: ELM327 session, ISO-TP parser, PID table, DTCs, VIN, Care schedule maths, trip computer, alarms, adapter self-test, demo ELM327 emulator. `dart test`
- `packages/serial_ffi/` — pure Dart (dart:ffi) serial ports for the desktop builds: Windows COM (USB + Bluetooth), Linux tty, macOS cu.*; tests run against a real Linux pty. `dart test`
- `app/` — Flutter app (MVVM + provider). `flutter test`, `flutter build apk --release`
- `docs/SPEC.md`, `docs/CHANGELOG.md`, `docs/session-format.md`, `docs/research/` — product spec, release notes, the `.revline` drive file, research studies

Recorded drives: *Record* on the phone writes `revline_YYYYMMDD_HHMMSS.revline` (plus a CSV). Share it to the PC and drop it on the desktop app's *Drives* page to chart it, see its codes and readiness, and compare it with other drives.

Android: compileSdk 37 (needed by flutter_local_notifications 23), targetSdk 36, minSdk 24.
Desktop and Android builds: GitHub → Actions → **Builds** → *Run workflow* (Windows zip, Linux tar.gz, Android APK; tick macOS for a zipped .app). Or locally: `flutter build windows` / `linux` / `macos` in `app/`.
iOS / macOS builds need a Mac (or the macOS CI runner).

**Android signing:** every APK is signed with one permanent release key, so a new version installs over the old one and keeps the app's data (Android refuses an update signed with a different key). Make the key once on the PC with `tools/make-signing-key.cmd`: it creates `C:\Users\<you>\Revline-signing\revline-release.jks` (never overwritten), backs it up, puts it into the repo's secrets and can start the build. With the secrets set, the *Builds* workflow signs with that key and checks the APK's certificate against `REVLINE_CERT_SHA256`. Until they are set, a hand-started run still builds a test APK signed with a throwaway debug key (`Revline-<version>-debug-key.apk`, with a warning); a `v*` release tag refuses to build without the key. Local builds read `app/android/key.properties` (git-ignored); without it they fall back to the debug key with a warning. Keep the key safe: losing it means the next install has to wipe the app.

Licence: MIT (see `LICENSE`). Bundled DM Sans font: SIL Open Font License (`app/assets/fonts/DMSans-OFL.txt`). Dependencies are MIT, BSD or Apache-2.0 and are listed under Settings → Licences.
