# PROD-030 — Architecture, interfaces and resilience verification

Task: PROD-030 (AGENTS.md §5). Owner: Lead Programmer (OpenBot). Branch: `prod-030-architecture`,
stacked on `prod-010.1-research-tracking` (merge order #45 → #47 → #48 → this). Base: `main`
`227359fec`. Date: 2026-12-15. Method: source reading on `main` + PROD-020 baseline runs
(PR #46: obd_core 518 pass, serial_ffi 5+9 skip, app 248+3 skip, tools 5 OK — all exit 0) +
targeted greps. No code changed.

## 1. Module map and boundaries

| Layer | Location | Boundary / contract |
|---|---|---|
| Protocol core | `packages/obd_core` | Transport-agnostic: ELM327 text protocol, binary-framed dongles, K-line, TP2.0, packs, care, computed, logging. Never sees sockets — only bytes in/out. |
| Serial FFI | `packages/serial_ffi` | Desktop serial port access; independent package, own tests. |
| App data | `app/lib/data/repositories`, `app/lib/data/services` | State (ChangeNotifier repositories) + IO (log, capture, drives, export, packs). Platform IO behind conditional stubs (`*_stub.dart` throw `UnsupportedError` on unsupported platforms — e.g. `drive_io_stub.dart`, `exporter_stub.dart`, `pack_io_stub.dart`). |
| App UI | `app/lib/ui/features/*` | Connect, live, codes, vehicle, care, dash, link, packs, terminal. Reads repositories; no protocol logic. |
| Tooling | `tools/` | Build version script; own unittest suite. |

Boundary check: `obd_core` imports nothing from the app (grep: no `package:revline`/app imports in
`packages/`); the app talks to the core only through the exported public surface
(`packages/obd_core/lib/obd_core.dart`, 30+ exports, all `src/` paths stable).

## 2. Core interfaces (verified on main)

- **`ObdTransport`** (`packages/obd_core/lib/src/transport.dart`): `incoming` byte stream,
  `isConnected`, the `done` completer (completes when the link drops unexpectedly or is closed),
  and `connect()`/`write(Uint8List)`/`disconnect()`. The protocol layer only ever sees bytes — BLE/SPP/
  Wi-Fi/USB/demo all implement this one contract, so swapping transports cannot change protocol
  behavior.
- **`ElmSession`** (`src/elm/elm_session.dart`): the single command owner. `send`/`sendRaw` with
  per-call timeout, `initialize` (handshake + protocol select), `probeCar`, `readVoltage`.
  Concurrency: `_chain` serializes commands; `_idleTimer` bounds the command in flight; a hard
  timer (`timeout * hardTimeoutFactor + searchingTimeout`) guarantees eventual completion;
  `_recoverPrompt` re-establishes the `>` prompt and `_closedAfterLostPrompt` marks a dead link.
  `dispose()` (line 673): marks link unusable, completes any pending prompt boundary, cancels the
  transport subscription and idle timer, closes the traffic controller — no leaked resources.
- **`DongleClient`/`framing`/`pack_loader`** (`src/dongle/*`): binary-framed adapter path with its
  own capture/pack-loading tests; separated from the ELM text path.
- **`ServiceStep`/service functions** (`src/uds/service_function.dart`): `isRead` is derived from
  the **service id of the request itself**, whatever `kind` says (line 121) — an imported step
  cannot be mislabeled as a write and slip a write past read-only gating. Writes are gated by
  conditions (RPM/voltage/STN checks, `ServiceConditions`) plus app-level double confirmation.
- **Repositories** (`app/lib/data/repositories/vehicle_repository.dart`): `ConnState`
  {idle, connecting, waitingForCar, connected, reconnecting, failed}; transport factory kept for
  reconnect; bounded auto-reconnect (3-minute `reconnectWindow`, attempt counter); `dispose()` →
  `disconnect()` → `super.dispose()` (verified line 1656).

## 3. Data flow

Transport bytes → `ElmSession` (parse/timeout/recovery) → protocol objects (`ElmResponse`, DTC,
UDS, packs) → `VehicleRepository` (state, logging, reconnection) → UI widgets. Log/capture sinks
(`RevLog`, scan capture) share one redaction path (`src/log/redact.dart`, `redact_test.dart`) —
no raw PII path exists.

## 4. Failure paths, lifecycle and cleanup — evidence

| Concern | Mechanism | Test evidence |
|---|---|---|
| Swallowed first ATZ / sleepy clones | wake CR + retry (`_wake`, handshake retry loop, elm_session.dart:341/400) | `handshake_test.dart` ("a swallowed first ATZ is retried after a wake-up CR") |
| Lost `>` prompt | `_recoverPrompt`; unusable link flag; `_closedAfterLostPrompt` | covered by PROD-030.1 (Codex, PR #33 — REVIEW, not re-verified here) |
| Incomplete/out-of-order ISO-TP | response parser validation | PROD-030.2 (Codex, PR #33 — REVIEW); `isotp_sequence_test.dart` present |
| Command timeout/cancellation | per-call timeout + hard timer + idle timer, all cancelled on completion (lines 310–333) | `session_test.dart`, `obd_core_test.dart` |
| Serial line-speed detect | per-candidate speed + wake CR (`serial_link.dart:97`) | `serial_test.dart`; serial_ffi suite (5 pass/9 skip on Windows stubs) |
| Reconnect after drop | `ConnState.reconnecting`, bounded window, counters; log continuity across reconnect | `vehicle_repository_test.dart` (app suite, green in PROD-020) |
| Platform-unsupported IO | stubs throw typed `UnsupportedError`; caught at call sites (e.g. vehicle_repository.dart:339) | app suite green on web/desktop paths |
| Write safety | `isRead` service-id gate; TP2.0 clear behind ignition/engine/battery gates + verified procedure; code clear double-confirm | `just_works_test.dart`, `service_function_test.dart` |
| Capture path/portability | `ScanRecorder` platform-native paths (fixed in PROD-020, commit `76f5aee`) | `tp20_scan_record_test.dart` 20/20 |

## 5. Targeted defect sweep

- No new blocking defect found in this pass. The one defect found near this area (ScanRecorder
  Windows prune silently disabled) was fixed inline in PROD-020 `76f5aee`.
- In-flight resilience work owned by Codex on PR #33 (PROD-030.1 prompt recovery, PROD-030.2
  ISO-TP validation, both REVIEW) covers the two deepest protocol-resilience gaps; this doc
  references rather than duplicates them. PROD-030's acceptance is complete once those land.
- Hardware-only failure modes (adapter brown-out under load, real-clone quirks) cannot be tested
  without an adapter — they belong to the PROD-050/060 gates with owner authorization, per §4.C.

## 6. Contract/resilience test coverage map (obd_core, 518 tests on main)

handshake, session/CSV drives, protocols, adapters+PIDs, read-PID-all, multi-PID fallback,
isotp_sequence, dongle (client/framing/capture/adaptation/pack-loader/vehicle-probe),
generic_scan, kline, tp20 (channel/elm/sim), packs UDS, brand packs, pack screen, service
functions, mode 05/06, vag module map, computed, alarms/trip, redact, log instrumentation,
traffic manual, vehicle probe validation, serial, rev_log hex. Every interface in §2 has at least
one contract test; malformed-input coverage is strongest on the ELM text path and ISO-TP; K-line
and TP2.0 have simulator-backed suites.

## 7. Verdict

- Module map, interfaces, data flow, boundaries, concurrency and error ownership: **mapped and
  verified** (§1–§3).
- Failure paths, lifecycle, cleanup, input validation, state transitions: **inspected with test
  evidence** (§4); targeted defect tasks: **none needed beyond already-filed/fixed items** (§5).
- Contract, malformed-input, timeout/cancellation, retry, restart, cleanup tests: **present** (§6);
  the two open resilience items are Codex-owned PR #33 (PROD-030.1/.2), in REVIEW.
- Acceptance: interfaces and resilience requirements verified with **no unresolved blocking
  defect** — pending Lead review of PR #33 for full closure.