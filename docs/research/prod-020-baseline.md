# PROD-020 — Reproducible baseline run

Task: PROD-020 (AGENTS.md §5). Owner: Lead Programmer (OpenBot). Branch: `prod-020-baseline`,
base `main` @ `227359fec`. Run: 2026-12-15. Worktree: `C:/Users/Warwick/OpenBot/Shared/revline-wt-roadmap`
(clean checkout at run start).

## 1. Toolchain and environment

| Component | Local | CI (pinned) | Match |
|---|---|---|---|
| Flutter | 3.50.1 stable (`C:\Users\Warwick\flutter`) | `FLUTTER_VERSION: 3.50.1`, stable, `subosito/flutter-action@v2`, ubuntu-latest | yes |
| Dart | 3.14.1 standalone (`C:\Users\Warwick\dart-sdk`); 3.14.0 bundled in Flutter | via flutter-action | yes |
| Python | 3.14.7 (`python`; no `python3` alias on this machine) | CI tools step | n/a (suite passes) |
| Lockfiles | `app/pubspec.lock` and package lockfiles committed; `pub get` resolves | — | — |
| Env vars | none required for these checks; no secret values recorded | — | — |

## 2. Results (commands, exit codes, counts)

| Suite | Command | Result | Exit |
|---|---|---|---|
| obd_core | `dart pub get` | OK | 0 |
| obd_core | `dart test` | **518 passed**, 0 failed | 0 |
| obd_core | `dart analyze` | No issues found | 0 |
| serial_ffi | `dart pub get` | OK | 0 |
| serial_ffi | `dart test` | 5 passed, 9 skipped | 0 |
| serial_ffi | `dart analyze` | No issues found | 0 |
| app | `flutter pub get` | **exit 1** — "Building with plugins requires symlink support" (Windows Developer Mode off). Package resolution completes before that step; analyze/test unaffected. CI (ubuntu) unaffected. Owner action only if native Windows plugin builds are needed here: enable Developer Mode. | 1 |
| app | `flutter analyze` | No issues found | 0 |
| app | `flutter test --exclude-tags shots` (first run) | 247 passed, 3 skipped, **1 failed** (§3) | 1 |
| app | `flutter test --exclude-tags shots` (after fix) | **248 passed, 3 skipped**, 0 failed | 0 |
| tools | `python -m unittest discover -s tools -p test_build_version.py` | Ran 5 tests, OK | 0 |

Full logs: `C:\Users\Warwick\AppData\Local\Temp\opencode\p020-*.log` (local machine; not committed).

## 3. Pre-existing failure found and fixed (PROD-050 merge-gate blocker)

- **Failure**: `app/test/tp20_scan_record_test.dart` → "scan recorder keeps the newest 20 captures".
  Deterministic on Windows (full suite and isolated rerun). Never fails on Linux CI because `/` is the
  path separator there — the bug is platform-specific, not a flake.
- **Root cause (product, Windows-only)**: `ScanRecorder` built capture paths with a hardcoded `/`
  (`run()`: `'${await dir()}/${fileName(...)}'`) and `_prune` derived the folder with
  `lastIndexOf('/')`. On Windows this means:
  1. `r.path` (forward slash) never matches `listSync()` paths (backslash) → the test failed; and
  2. `_prune` threw `RangeError` (`lastIndexOf` → −1), silently swallowed by its catch →
     **the 20-capture cap was never enforced on Windows** (observed: 26 files left after a run).
- **Fix** (this branch): `scan_recorder.dart` — new `_join()` using `logPathSeparator` (the same rule
  as `debug_log.dart`'s `_join`; io: `Platform.pathSeparator`, stub: `/`); `_prune` derives the folder
  with `lastIndexOf(RegExp(r'[\\/]'))` (the same pattern as `debug_log.dart`'s `_baseName`).
  Test: expected/created paths use `package:path` (`p.join`), consistent with the 0.1.18 convention
  ("expected paths use `package:path`").
- **Verification**: `tp20_scan_record_test.dart` 20/20 pass; `flutter analyze` clean; full app suite
  248 passed + 3 skipped, exit 0. No other `lastIndexOf('/')` occurrences exist in `app/lib`.

## 4. Environment limitations (not repo defects)

- Windows Developer Mode off → `flutter pub get` exits 1 at the plugin-symlink step (§2). Tests and
  analysis are unaffected; CI runs on ubuntu-latest and is unaffected.
- Repo-wide CI caveat: PR `startup_failure` merge-ref issue (see `prod-000-baseline-inventory.md` §3).
  This branch touches `app/**`, so its PR **will** trigger Builds + Bluetooth checks and is subject to
  that issue until it clears; local results above are the baseline evidence regardless.

## 5. Acceptance

Required baseline checks pass locally (obd_core, serial_ffi, app, tools all exit 0 after the fix); the
only non-zero exit is the documented Windows environment limitation (§2, §4), with no hidden failures
and no relaxed thresholds. PROD-020 → REVIEW, pending Repo Lead / CI Auditor verification.