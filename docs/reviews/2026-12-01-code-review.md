# Revline code review and improvement proposals

Date: 2026-12-01. Reviewed repository: `walladanger/Revline`.

Reviewed default-branch commit: `319fb4d730c2ed2af36296cc341878f1377dd0ef` (main, application version advertised as 0.1.16). This report is the only proposed repository change. No implementation, dependency, configuration, vehicle data, or test code has been changed.

## Scope and evidence limits

This is a full-snapshot, risk-focused static review rather than a review of one PR. Focus: vehicle-writing boundaries, imported pack handling, data movement, telemetry correctness, LAN linking, transport lifecycle, logging/export, native serial access, and build checks. It does not establish that every defect has been found.

The review read the service runner and UI call paths, ELM session and OBD client, pack parser/repository/file I/O, data-folder move/copy services, export/redaction code, vehicle and link repositories, BLE/Classic transports, Windows/POSIX serial implementations, trip computer and selected tests, plus README and build workflow. Large feature areas such as every PID formula, every UI interaction, all dongle firmware variants, and all native ABI combinations were not independently validated. No repository AGENTS.md or `.compound-engineering/config.yaml` was found in the pinned tree; default report location is `docs/reviews`.

No Dart or Flutter executable was available in the review workspace. No app, hardware, vehicle, simulator, or new regression test was executed. Findings below are supported by source paths; their runtime preconditions and hardware limits are explicit. There are no findings labeled reproduced.

GitHub context checked at review time: the Builds run [46526534184](https://github.com/walladanger/Revline/actions/runs/46526534184) passed for the reviewed commit. The latest PRs, including #10 (debug logs/storage), #9 (pack screens), #8 (Windows installer), and #2 (protocol coverage), were merged. The open issues and open PR lists returned none. Passing CI does not establish physical-adapter or vehicle qualification.

## Actionable findings

Verdict: address R1-R3 before enabling imported write procedures or describing draft replay as guaranteed read-only. R4-R9 are focused reliability/security corrections. No Critical finding is asserted.

| ID | Priority | Confidence/status | Consequence | Suggested action |
| --- | --- | --- | --- | --- |
| R1 | High | Confirmed static boundary defect | A nominally read-only imported step can contain a second ELM command | Validate complete byte-string grammar at import and transmission |
| R2 | High | Confirmed static correctness defect | Empty expected-response prefix treats refusal as success | Require and validate positive expected responses before execution |
| R3 | High | Confirmed static safety gap; physical effect conditional | Writes can proceed after required adapter addressing was rejected | Fail closed on required addressing setup |
| R4 | Medium | Confirmed static resource-control gap | Remote pack size, decompressed size, and total transfer duration are unbounded | Bound compressed/decompressed input and total operation time |
| R5 | Medium | Confirmed static update-failure window | Failed final rename can remove the previously installed pack | Replace without first discarding the old version |
| R6 | Medium | Confirmed static migration correctness defect | Different same-size files are treated as duplicates and omitted from the new root | Compare contents or preserve both |
| R7 | Medium | Confirmed static freshness gap | Missing PID readings can keep adding distance/fuel using cached values | Track per-sample freshness before integration |
| R8 | Medium | Confirmed static LAN exposure; attacker access conditional | Pairing code and telemetry cross LAN in plaintext; short code has no attempt limit | Add authenticated encryption and bounded pairing |
| R9 | Medium | Confirmed static lifecycle gap | Handshake timeouts leave an opened WebSocket without an owned cleanup path | Close local socket on every unsuccessful handshake |

### R1 — Imported read-only steps can contain a second command

Evidence: [ServiceStep.isRead and JSON parsing, lines 121-139](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/uds/service_function.dart#L121), [replayReads selection and transmission, lines 474-490](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/uds/service_function.dart#L474), [ElmSession.request, lines 546-548](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/elm/elm_session.dart#L546), and [raw command write, line 237](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/elm/elm_session.dart#L237).

Trigger: a malformed or malicious installed pack supplies a request beginning with a read service but containing an embedded carriage return; the user selects replay of that draft over an ELM transport. Parsing removes ordinary spaces but leaves CR/LF. `isRead` examines only the first byte, and the transmitter appends the entire string followed by CR. An illustrative string is `22F190\r2EF19000`: its first service is a read, but its serialized line contains another command. Actual ECU acceptance and effect depend on addressing, session, adapter, and ECU policy; no real vehicle write was performed in this review.

Smallest fix: decode every pack request as one bounded, nonempty, even-length hexadecimal byte sequence; reject CR, LF, control characters, and trailing commands. Validate again at the OBD-request boundary while keeping the intentional raw terminal API separate. Classify replay from validated bytes rather than a prefix of arbitrary text.

Verification: import cases with CR, LF, tabs, odd lengths, nonhex suffixes, and oversized requests; exercise draft replay using a recording transport. Invalid requests must be rejected before any adapter write and may not emit a second command. Valid read requests must continue to work.

### R2 — Missing expected responses turn negative replies into success

Evidence: [JSON defaults, lines 136-141](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/uds/service_function.dart#L136), [positive-match branch before negative-response handling, lines 414-431](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/uds/service_function.dart#L414).

Trigger: a pack procedure marked verified omits `expect` or supplies an empty string and otherwise meets execution gates. Every returned hex string starts with the empty prefix, including a UDS negative response. The runner records OK and continues the remaining sequence instead of stopping on refusal. This is a source-confirmed control-flow error, not proof that a particular ECU would accept the following writes.

Smallest fix: reject steps without a valid nonempty positive response prefix and bound prefix/request sizes and timeout values. Handle and correlate negative replies before treating a response as positive. Keep prefix matching only where variable-length positive data is intended.

Verification: a recording simulator returns a negative reply on a step with missing/empty expected text; no later write may be sent. Add malformed-prefix cases and a legitimate positive response with variable trailing data.

### R3 — Required addressing setup ignores adapter errors

Evidence: [service addressing setup, lines 392-407](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/uds/service_function.dart#L392), [send skips error checking when requested, lines 187-203](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/elm/elm_session.dart#L187).

Trigger: an adapter answers an error such as `?` to a required `ATSH` or receive-address command without disconnecting. The helper calls `send(checkErrors: false)` and never inspects its result, then transmits the procedure. The prior header/filter can remain active. Writes may target the wrong address or responses may be accepted from an unintended source. Exact physical behavior is adapter- and ECU-dependent and remains untested.

Smallest fix: verify required transmit-address and response-correlation configuration before procedure requests. Abort cleanly when those settings cannot be established. Distinguish optional compatibility/performance adjustments from mandatory addressing rather than making every optional flow-control command a blanket hard requirement.

Verification: a transport fixture rejects ATSH while keeping the previous functional header; assert that no procedure request is written. Also test rejected receive configuration, cleanup, and adapters that legitimately do not support optional tuning commands.

### R4 — Pack downloads and decompression lack resource ceilings

Evidence: [HTTP download and gzip decode, lines 45-68](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/packs/pack_io_io.dart#L45), [repository decoding path](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/repositories/pack_repository.dart#L362).

Trigger: a user imports a very large remote file, a highly compressible archive, or a server sends chunks slowly enough to keep the connection active. All compressed bytes accumulate in `BytesBuilder`; gzip decode materializes unbounded output. `Stream.timeout(Duration(minutes: 10))` is an inactivity timeout between events, so it does not impose the documented ten-minute total cap. Moving parsing to an isolate does not isolate the process from memory exhaustion.

Smallest fix: set explicit compressed-size, decompressed-size, JSON complexity/row-count, and total-operation limits. Reject oversized Content-Length early, enforce a running byte count when no length is supplied, and abort the HTTP request on total deadline or user cancellation.

Verification: oversized declared body, unknown-length body crossing the cap, gzip expansion beyond the cap, cancellation, and a slow stream that never reaches the inactivity threshold. Errors must be bounded and leave the installed pack unchanged.

### R5 — Pack update deletes the old file before replacement succeeds

Evidence: [writeFileBytes, lines 31-37](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/packs/pack_io_io.dart#L31).

Trigger: the temporary file is fully written, the old pack is deleted, and the final rename fails due to a filesystem error, locking, removal of the volume, or process interruption. The installed version no longer exists at its original path; after restart the pack is unavailable. The fixed `.part` name also merits serializing concurrent updates to the same pack.

Smallest fix: use a platform-appropriate replace operation or a backup/restore transaction that preserves the last good destination until replacement is committed. Use unique temporary paths and serialize same-pack writes; clean recoverable remnants on startup without deleting the only valid copy.

Verification: inject final-rename failure and process interruption at each stage, reopen the repository, and verify that a complete old or new pack remains discoverable. Include simultaneous same-ID installs.

### R6 — Same-name, same-length files are silently treated as duplicates

Evidence: [FolderMoves.target, lines 104-117](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/storage/data_folder_moves.dart#L104), [root switch after copy, lines 296-319](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/storage/data_folder.dart#L296).

Trigger: the chosen destination already contains a file with the same basename and byte length as a different source file. `target` returns null without comparing contents, so the source is skipped and the application switches to a root containing only the other version. This does not by itself delete the skipped source; it can hide a distinct recording/log/pack in the old root and inaccurately present the move as complete.

Smallest fix: establish content equality using a streamed hash or byte comparison before skipping. Otherwise retain both with the existing numbered-name policy. Report skipped-identical and unresolved files separately.

Verification: equal-length files with different contents must both remain accessible after a root change. Truly identical files may deduplicate. Repeat across fallback reclaim, legacy migration, and normal root switching.

### R7 — Cached telemetry is integrated as though it were freshly sampled

Evidence: [poll-cycle merge followed by trip.update(values, now), lines 817-826](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/repositories/vehicle_repository.dart#L817), [integration and retained input state, lines 188-211](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/packages/obd_core/lib/src/computed/trip_computer.dart#L188).

Trigger: speed or fuel PID replies stop arriving while other PIDs keep the poll cycle successful. Only returned entries overwrite the persistent `values` map; `trip.update` receives that whole map and a new timestamp. Previously measured speed/fuel can continue adding distance/fuel even though no fresh measurement exists. The five-second cycle-gap check cannot detect this per-PID stale-data case.

Smallest fix: retain per-PID sample timestamps/quality and pass fresh samples or an explicit bounded freshness policy to calculations. Preserve old display values only with a stale indication. Clear retained integration inputs when the trip resets; do not merge the separate user action for acceleration reset without a product decision.

Verification: omit speed or fuel across successful cycles with other live PIDs; totals must stop or follow the explicit bounded interpolation policy, and stale values must not appear as fresh measurements. Test recovery, long gaps, and reset followed by a missing first sample.

### R8 — LAN link sends its reusable pairing code and telemetry in plaintext

Evidence: [six-digit object-lifetime code and all-interface binding, lines 228-251](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/platform/io_bits_io.dart#L228), [authentication handling, lines 282-305](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/platform/io_bits_io.dart#L282), [unencrypted client URL and hello, lines 361-371](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/platform/io_bits_io.dart#L361).

Trigger: LAN linking is enabled on a network with an observing or reachable untrusted peer. The `ws://` handshake carries the pairing code without encryption and subsequent frames carry telemetry. The host accepts repeated connections without a pairing deadline, per-peer attempt budget, or cooldown; the six-digit code persists for that host object. A successful pairing permits telemetry injection into the desktop display. No remote vehicle-command capability was established, and public-internet exposure is not assumed.

Smallest fix: protect the session with authenticated encryption and explicit peer verification. Rotate/expire pairing material; use a sufficiently strong QR secret or a rate-limited short-code pairing exchange, bound unauthenticated sessions, and make the selected network interface/trust scope explicit.

Verification: observe that no pairing secret or telemetry is readable on the wire; repeated invalid attempts must hit a limit; expired/rotated credentials must fail. Authenticated valid peers must still reconnect through the documented flow.

### R9 — Failed LAN welcome handshake does not close its socket

Evidence: [client handshake ownership, lines 356-379](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/platform/io_bits_io.dart#L356), [failed repository connection drops the client, lines 70-80](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/repositories/link_repository.dart#L70).

Trigger: a server accepts the WebSocket but sends no welcome. `first.future.timeout` throws before `_ws` receives the socket. The local `ws` has no timeout cleanup; the repository discards the failed client reference. Repeated attempts can leave sockets/listeners active. Malformed server JSON in the unguarded listener is a related error path that should also close the handshake cleanly.

Smallest fix: assign ownership before waiting, keep the stream subscription, and close/cancel both in a finally block unless handshake completion transfers ownership. Validate incoming message shape and handle stream errors explicitly.

Verification: a local test server accepts then stays silent; after the timeout, server-side active connections must return to zero. Repeat many attempts, malformed JSON, remote close before welcome, explicit unlink, and a successful reconnect.

## Improvements that add value, without a rewrite

| Proposal | Evidence and benefit | Suggested validation |
| --- | --- | --- |
| Add pre-merge CI for source changes | [builds.yml lines 7-15](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/.github/workflows/builds.yml#L7) starts only manually or on version tags. Keep installer builds manual/tagged if desired, but automatically run Dart/Flutter analysis and relevant tests on PRs. | Open a docs-only and a code PR; verify source changes get checks, and expensive/signing jobs stay scoped. |
| Pin release-workflow actions and constrain token permissions | The build workflow uses moving action tags such as checkout@v7/flutter-action@v2 and has no explicit top-level permissions. Immutable action SHAs plus explicit read-only defaults reduce supply-chain and accidental-write scope. This is hardening, not a confirmed compromised dependency. | Validate YAML/action references and build from a test branch with read-only contents access. |
| Qualify a small real-hardware matrix | Simulator and CI checks are useful but do not establish BLE/Classic behavior, OS serial ABI behavior, or a particular vehicle's write procedures. Track exact adapter/firmware/OS/car/procedure as verified, partial, blocked, or untested. | Read-only smoke first; supervised write qualification with reversible, documented expectations and hardware-specific evidence. |
| Strengthen imported-procedure provenance | `verified` is pack-provided metadata, and direct file/link installs need not have an externally trusted digest. Document what verified means, separate author assertions from locally reviewed captures, and consider signed catalogs or pinned trusted hashes for distributable write procedures. | A changed/replaced catalog or pack may not silently inherit a prior trust decision. A local draft must remain inspectable/readable without granting write trust. |
| Use independent export scratch directories | [exporter_io.dart](https://github.com/walladanger/Revline/blob/319fb4d730c2ed2af36296cc341878f1377dd0ef/app/lib/data/services/export/exporter_io.dart#L41) uses a shared `.tmp` directory and cleanup. The current UI may serialize exports, but an explicit exporter-level queue or unique per-operation directory avoids future concurrent export cleanup races. | Two overlapping exports/cancellation paths must not remove each other's temporary files or archives. |

## Existing protections worth keeping

The runner re-reads safety conditions and treats unknown gate values as failure. UI service selection filters vehicle applicability and blocks captured drafts. The adapter repository uses exclusive-operation paths. Storage moves try to copy before switching roots, refuse overwriting different-length collisions, and remove only copied originals. Debug export redaction is distinct from a clearly labeled personal unredacted backup. Pack parsing is off the UI isolate. Android tag builds require the configured permanent signing key and verify its certificate; no signing-key value was retrieved or exposed in this review.

These controls reduce risk but do not remove the specific boundary and failure-path defects above.

## Proposed fix order

1. One validated OBD request grammar, validated nonempty expected responses, and mandatory address-setup acknowledgement (R1-R3), with recording-transport regression evidence.
2. Bounded pack ingestion and failure-safe update replacement (R4-R5).
3. Content-aware data migration and fresh-sample accounting (R6-R7).
4. LAN pairing/session confidentiality and failure cleanup (R8-R9).
5. Pre-merge CI and a hardware qualification tracker, followed by focused hardening proposals that match the deployment model.

All items are proposals. No implementation changes were made by this report.
