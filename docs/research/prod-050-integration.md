# PROD-050 — Integration, persistence and recovery (hardware-free verification)

Task: PROD-050 (AGENTS.md §5). Owner: Lead Programmer (OpenBot). Branch: `prod-050-integration`,
stacked (merge order #45 → #47 → #48 → #49 → this). Base: `main` `80ede1f`. Date: 2026-12-15.
Dependencies PROD-030 (PR #49) and PROD-040: PROD-040 is still IMPLEMENTING (in-flight Codex work),
so this pass verifies the software-side inventory and recovery behaviour and records the
hardware/owner-gated remainder explicitly. No code changed.

## 1. Integration endpoints (inventory)

| Endpoint | Implementation | Boundary |
|---|---|---|
| Demo ECU | `packages/obd_core/lib/src/demo/demo_elm.dart` | In-process; no hardware, CI-safe. |
| BLE | `app/lib/data/services/ble_transport.dart` (universal_ble) | Implements `ObdTransport`; bytes-only contract. |
| Bluetooth Classic SPP | `app/lib/data/services/classic_transport.dart` | Android/desktop serial; `ObdTransport`. |
| Wi-Fi TCP (+ Find) | transport layer over `ObdTransport` | LAN only; no cloud path exists. |
| USB serial | `packages/serial_ffi` (desktop), usb-serial-for-android | Line-speed detection (`serial_link.dart:97`). |
| Link (phone → desktop dash) | desktop `HttpServer`/WS (`app/lib/data/services/platform/io_bits_io.dart:221–249`, binds anyIPv4 on a chosen port), QR + token pairing (`app/lib/ui/features/link`) | Token-checked; local network only. |
| Data packs | `app/lib/data/services/packs/pack_io*.dart` (documents dir on mobile/desktop; typed stub elsewhere) | User-supplied pack files only. |
| Drives / export / scan capture | `path_provider` documents dir (`drive_io_io.dart`, `exporter_io.dart`, `capture_file_io.dart`) | Platform-native paths (ScanRecorder fix `76f5aee`). |

## 2. Stored data and permissions

- **SharedPreferences**: settings, care schedule, drive library, garage, packs
  (`settings_repository.dart`, `care_repository.dart`, `drive_library.dart`,
  `garage_repository.dart`, `pack_repository.dart`). Grep 2026-12-15: **no schema-version or
  migration code** — keys are additive in practice; recorded as a finding (§5), not a defect claim.
- **Documents dir**: drive sessions (`.revline` CSV), exports, scan captures, debug log.
- **Android permissions** (`AndroidManifest.xml`): BLUETOOTH_SCAN (`neverForLocation`),
  BLUETOOTH_CONNECT, legacy BLUETOOTH/ADMIN/FINE_LOCATION capped at `maxSdkVersion=30`,
  INTERNET, ACCESS_NETWORK_STATE, ACCESS_WIFI_STATE, CAMERA (QR pairing), WAKE_LOCK,
  WRITE_EXTERNAL_STORAGE (`maxSdkVersion=29`). Scoped, purpose-bound, no cloud permissions.
- **Secrets**: none stored; Link pairing token is per-session and checked server-side.

## 3. Protocol versions in use

ELM327 AT text (ATZ/ATRV/STI/SP0 detection), ISO-TP (ISO 15765-4), KWP2000 (TP2.0/STN channel),
UDS over standard `7E0–7E7` + `7DF` probe and pack-driven profiles, K-line (KW1281/VCDS-style
sessions), binary-framed dongles (`src/dongle/*`). Version/protocol negotiation is explicit
(`ObdProtocol`, `connection_details.dart` shows bus + serial speed to the user).

## 4. Failure modes and recovery — verified behaviour

| Failure | Handling | Evidence |
|---|---|---|
| Adapter link drop | `VehicleRepository` `ConnState.reconnecting`, bounded 3-min window, attempt counters; log continuity across reconnect | `vehicle_repository_test.dart` (app suite green, PROD-020) |
| Lost ELM `>` prompt | `_recoverPrompt`, `_closedAfterLostPrompt`; deep fix owned by PROD-030.1 (Codex PR #33) | `handshake_test.dart`; PROD-030 doc §4 |
| Command timeout | per-call timeout + hard timer + idle timer, all cancelled on completion | `session_test.dart` |
| Corrupt drive CSV | `DriveSession.fromCsv` throws `FormatException` on bad headers | `session_test.dart:200` |
| Malformed/out-of-order ISO-TP | parser validation; deep fix owned by PROD-030.2 (Codex PR #33) | `isotp_sequence_test.dart` |
| Unsupported platform IO | typed `UnsupportedError` stubs, caught at call sites | app suite green |
| Capture cap on Windows | `ScanRecorder` platform-native paths (fixed `76f5aee`) | `tp20_scan_record_test.dart` 20/20 |
| Duplicate events | ELM response parser dedups/validates per ECU (PROD-030.2 scope) | PR #33 (REVIEW) |

## 5. Upgrade/migration and compatibility — remainder (owner-gated)

- No explicit settings migration framework exists; SharedPreferences keys are additive, so
  downgrade/upgrade risk is low but **unverified against representative prior data** — needs the
  owner's older app data (0.1.x releases) to test properly.
- Drive `.revline` CSV round-trip is tested at unit level; a cross-version fixture set (data written
  by 0.1.16–0.1.18 reads in 0.1.19+) is the right acceptance case — requires prior release builds.
- Backup/restore: exports (CSV/PDF-pending) are the user-visible backup path; restore-from-export
  is not implemented (recorded, no task filed — owner decision if wanted).
- Cleanup: log/capture dirs are user-managed via Settings → Debugging & logging; prune bug fixed.

## 6. Verdict and status

- Inventory, permissions, protocol versions, failure modes and software-side recovery: **done** (§1–§4).
- Upgrade/migration against representative prior data, backup/restore acceptance, and real-adapter
  disconnect/reconnect on hardware: **owner/hardware-gated** (§5) — steps recorded above.
- PROD-040 completion is a dependency for final acceptance; this record moves to REVIEW (OpenBot)
  with the gated remainder listed so the Lead can re-gate after PROD-040 lands and the owner can
  schedule the hardware/prior-data run.