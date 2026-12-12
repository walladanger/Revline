# obd2_kit comparison (PROD-040.5)

On 2026-12-12 we reviewed [`obd2_kit`](https://github.com/AbdeldjalilChougui/obd2_kit)
at commit `24a3016f3cf88ea394b43182b71733ea91be7908` (v0.1.0) as a possible
replacement for Revline's connection layer. We decided **not** to adopt it and
to port its two useful ideas into `obd_core` instead.

## Why not adopt it

- `obd_core` already has a transport abstraction (`ObdTransport`) with BLE
  (`universal_ble`), Classic SPP (`flutter_classic_bluetooth`), Wi-Fi TCP, USB
  OTG, desktop serial and a demo simulator. `obd2_kit` ships only TCP.
- `obd2_kit` covers SAE J1979 only. Revline's UDS module scan, K-line (5-baud
  and fast init), TP20/KWP2000, native-dongle protocol and Mode 05/06 all run
  on `obd_core`'s `ElmSession`. Running two ELM command queues against one
  adapter would be unsafe, and replacing `ElmSession` would drop those features.
- It is v0.1.0 and a few months old.

## What we took

| obd2_kit behaviour | obd_core change |
|---|---|
| ISO-TP consecutive frames must carry the expected sequence number (1..F, wrap to 0); a gap throws | `_reassembleIsoTp` drops that ECU's message on a gap, repeat or reorder and logs a warning on `revline.elm`. Other ECUs in the same reply are unaffected. In-order but incomplete messages are still emitted, as before. |
| Headerless `0:`/`1:` line index gap throws | `_parseHeaderless` drops the message on a segment-index gap or repeat. |
| `ObdClient.readPidAll(pid)` returns one reading per ECU; `readPid` picks the lowest ECU id | `ObdClient.readPidAll(PidDef)` returns `Map<String, PidReading>` ordered by `compareEcuIds` (11-bit before 29-bit, then by id). `PidReading.ecu` is set for these readings. |

Dropping instead of throwing keeps existing callers working: a missing reply is
already handled everywhere, an exception type from the parser is not.

## Not changed (possible follow-ups)

- `readPids` (live polling) still keeps the **first** answer per PID in reply
  order. `obd2_kit` prefers the lowest ECU id. Switching would make live values
  stable when two modules report the same PID, but changes behaviour, so it
  needs its own task.
- `obd2_kit`'s API notes are kept in the project files, not in the repo.

## Verification

Unit tests only: `packages/obd_core/test/isotp_sequence_test.dart` and
`test/read_pid_all_test.dart`. No physical adapter or vehicle was used.
