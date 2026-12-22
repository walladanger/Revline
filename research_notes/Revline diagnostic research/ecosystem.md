# Standard OBD, BMW, preOBD, and drive analysis

## What improvements carry across adapters?

### Takeaway

The Dart references expose two reproducible correctness gaps in Revline: a late ELM prompt can complete the next command, and ISO-TP reassembly accepts an out-of-sequence consecutive frame as complete. These are higher-value changes than adding another SDK.

### Cited Findings

- `obd2_kit` 0.1.0 documents FIFO command serialization, cancellation before transmission, bounded command interruption/draining after timeout, and per-ECU ISO-TP sequence checks including F-to-0 rollover. It also documents round-robin overdue PID scheduling and headers-off framing. [Package README](https://pub.dev/packages/obd2_kit#features) · [MIT source](https://github.com/AbdeldjalilChougui/obd2_kit)
- The actual upstream implementation sends a space rather than a carriage return, since a bare carriage return can repeat the last ELM command. The implementation resumes after a one-second default drain timeout even if the prompt never arrives, so the README's absolute isolation claim is stronger than the code. Revline can use a stricter rule: if bounded resynchronization fails, close/reinitialize the session before releasing the next request. The upstream frame parser rejects bad sequence and incomplete payloads by throwing across the input, so retain per-ECU isolation for Revline's multi-responder scans. [obd2_kit command source](https://github.com/AbdeldjalilChougui/obd2_kit/blob/main/lib/src/elm/elm327.dart#L294-L325) · [obd2_kit parser](https://github.com/AbdeldjalilChougui/obd2_kit/blob/main/lib/src/frames/frame_parser.dart#L168-L192) · [Elm Electronics ELM327 datasheet, pp. 9 and 12](https://www.elmelectronics.com/wp-content/uploads/2017/01/ELM327DS.pdf#page=12)
- Revline serializes sends in `_chain`; `_exec` clears the waiter on timeout, and `_onBytes` completes whichever waiter is current at the next prompt. On Windows at PR #29 head `15ffa7a57e0ba74a74fb7a1eb9f398b838536211`, a temporary scripted transport reproduced this with no vehicle or adapter: `010C` timed out at 100 ms, then `010D` started. The first command's delayed reply and prompt arrived at 250 ms, and the second command returned `[41 0C 1A F8]`. Its own synthetic speed response was scheduled a second after it was sent. The probe exited 0 and verified the mistaken reply, not a repair. [Revline queue and timeout implementation](https://github.com/walladanger/Revline/blob/15ffa7a57e0ba74a74fb7a1eb9f398b838536211/packages/obd_core/lib/src/elm/elm_session.dart#L176-L297)
- A separate temporary parser probe at the same revision supplied `7E8 10 09 49 02 01 41 42 43` followed by `7E8 22 44 45 46 00 00 00 00`, with sequence 1 skipped. Revline emitted the nine-byte payload as a regular `ObdMessage`. With only the first frame, it still emitted the six-byte partial as a regular message. The source appends consecutive payloads irrespective of the sequence nibble and explicitly emits pending partial buffers. [Revline ISO-TP parser](https://github.com/walladanger/Revline/blob/15ffa7a57e0ba74a74fb7a1eb9f398b838536211/packages/obd_core/lib/src/elm/elm_response.dart#L174-L215)
- The Flutter `obd2` example is Android BLE-focused and illustrates connection/stream states. Its presentation converts missing values to zero. Revline's spec requires a missing/no-signal display. The old Apache-2.0 `android-obd-reader` is a Java PID and older Android comparison point; the repository was archived November 10, 2017. [Flutter example](https://pub.dev/packages/obd2/example) · [Android OBD Reader](https://github.com/pires/android-obd-reader) · [Revline product spec](https://github.com/walladanger/Revline/blob/main/docs/SPEC.md#4-user-stories)
- Revline PR #20 already proposes J1979 corrections for PIDs 12, 13, 1C, 1E and 41 plus Mode 09 CVN and IPT. Cross-reference parser fixtures and adapter catalog work with that open PR before creating overlapping changes. [Revline PR #20](https://github.com/walladanger/Revline/pull/20)

### Inferences

- First acceptance fixture: a stale A response and prompt arrive after A timed out but before B's reply. Verify B is absent from the transport until adapter readiness is established, B only receives its own reply, and absence of a prompt causes bounded disconnect/reinit. Add split chunks, back-to-back prompts, search timeout, concurrent commands, queued cancellation and disconnect. Test recovery without resending the timed-out command. Use manufacturer guidance for interrupt semantics and verify exact behavior on clones; a blind carriage return can repeat a prior command.
- Second acceptance fixture: track sequence nibble and declared length per ECU. Exercise missing/duplicate/out-of-order frames, interleaved ECUs, wrap F-to-0, truncated single and multiframe reports, and ELM headers-off formatting. Keep partial data available for diagnosis without passing it to typed VIN/DTC/data consumers as complete. Validate compatibility with current formatted-adapter captures before tightening all call sites.
- Prefer narrowly scoped tests and repairs to Revline's existing pure Dart transport and parser stack. The references' conventional PID, DTC, VIN and poll operations overlap with `obd_core` already.

### Gaps

- The two failures were demonstrated with synthetic bytes only. Frequency on real ELM327/ELM329/STN hardware is unmeasured. Vendor-interrupt behavior has to be verified across transports and adapter variants.

## How should Revline use BMW sources?

### Takeaway

A limited read-only BMW/MINI slice can reuse the data-pack UX pattern. It needs a BMW-capable transport and source-backed ECU/signal definitions before pack screens can read real BMW data.

### Cited Findings

- EdiabasLib is a GPL-3.0 .NET EDIABAS interpreter that reads `.GRP` and `.PRG` jobs. It distinguishes D-CAN, BMW-FAST, KWP2000 BMW, DS2 and older variants. Its readme lists normal FTDI USB D-CAN/K-line, constrained genuine-style ELM for D-CAN, special firmware for broader paths, and ENET Wi-Fi for BMW F models. An ELM banner or electrical connector alone cannot establish any enhanced protocol. [EdiabasLib hardware and protocol support](https://github.com/uholeschak/ediabaslib#android)
- Deep OBD's generator discovers ECUs, lets users select a diagnostic job and a named result, tests the value, then saves generated configuration into page tabs and enables logging by tag. Revline already has data-only packs with module rows and screen definitions, and a Wi-Fi TCP transport whose bytes feed an ELM session rather than a BMW Ethernet session. [Deep OBD manual](https://uholeschak.github.io/ediabaslib/docs/Deep_OBD_for_BMW_and_VAG.html#your-first-configuration) · [Revline data-pack model](https://github.com/walladanger/Revline/blob/main/packages/obd_core/lib/src/packs/data_pack.dart) · [Revline Wi-Fi transport](https://github.com/walladanger/Revline/blob/main/app/lib/data/services/platform/io_bits_io.dart)
- BMW AI Bridge's authors report 19 of 19 finished ECU reads and 54 of 54 telemetry reads on a BMW F48 X1 xDrive28i via ENET. This is a single vehicle, tool-owned evidence, and the bridge depends on separately supplied Windows E-Sys, ISTA+, EDIABAS and BMW datasets. [BMW AI Bridge, Live Vehicle Verification](https://github.com/PolcioHubi/bmw-ai-bridge#feature-matrix)
- The Revline scope specifically reserves manufacturer programming and excludes security unlocking, immobiliser work, odometer changes and emissions defeat. [Revline specification](https://github.com/walladanger/Revline/blob/main/docs/SPEC.md)

### Inferences

- Pilot one known vehicle/chassis and one verified interface. A suitable first deliverable identifies one ECU, reads stored faults and presents one verified live value unit/scaling with a locally obtained authorized read-only trace and an offline replay. Deep OBD's ECU → job → result → test → save pattern maps well to that experience.
- Treat ENET framing/discovery separately from USB K+DCAN and ordinary ELM Wi-Fi. Transport should be keyed to the vehicle and adapter, with ECU/device data provenance. Keep PRG/GRP interpreters, proprietary BMW datasets and vendor binaries outside integration scope unless separately approved and licensed.

### Gaps

- No BMW vehicle trace was obtained in this task. No claim of broad chassis coverage or of ENET operation in current Revline follows from the references.

## Is preOBD a useful classic-car target?

### Takeaway

Yes, as a separately enabled and version-aware sensor profile backed by documented frames. It is a practical consumer compatibility target even before custom sensors because standard Mode 01 can be checked through Revline’s normal path.

### Cited Findings

- preOBD reads existing or added senders and emits standard and project-specific Mode 01 values over CAN. The maintainer's reference distinguishes standard Mode 01 from fourteen project assignments 0xAA–0xB7. It lists each payload width/scaling and an ISO-TP multi-frame example for 0x70. It also explains that old configurations can continue returning legacy encodings, including 0xA4 for transmission temperature, 0xA1 for elevation, and 0xA2 for coolant level, all overlapping J1979 assignments. [preOBD PID reference, pinned revision](https://github.com/preobd/preOBD/blob/32532bbb44fe129f3fd126f1aa1ddbf44ab6f275/docs/reference/OBD2_PID_REFERENCE.md)
- The preOBD repo specifies a custom MIT + NonCommercial licence for its software and directs commercial users to contact the project. Use the interoperability documentation and independently authored/replayed examples; obtain required permissions before shipping upstream code, copied tables or XML definitions. [preOBD licensing](https://github.com/preobd/preOBD#license) · [Exact licence text](https://github.com/preobd/preOBD/blob/32532bbb44fe129f3fd126f1aa1ddbf44ab6f275/LICENSE)
- Revline already discovers bitmap ranges through C0, but only surfaces definitions from the global `pidTable` and parses using global `pidById` lengths. Discovery alone can observe custom bits without having a safe way to decode them. [Revline OBD client](https://github.com/walladanger/Revline/blob/main/packages/obd_core/lib/src/obd_client.dart#L80-L127) · [Revline PID decoder](https://github.com/walladanger/Revline/blob/main/packages/obd_core/lib/src/pids/pid_table.dart#L350-L376)

### Inferences

- Test the standard PID path first on one board, preserving missing unsupported senders. Then add an explicit preOBD profile with a per-device, per-response-ID decoder registry and current-versus-legacy mapping selected from supported documented configuration, not guessed from the mere presence of 7E8. Use offline vectors for `41 AA 06 40` → 120 °C (2-byte CHT) and `41 B0 01 90` → 300 kPa gauge, plus a multiframe 0x70 fixture, batching and a factory ECU using the overlapping legacy identifiers.
- Use a device profile outside the global PID namespace. Separate source IDs prevent preOBD and a factory ECU returning the same PID from silently overriding each other's reading.

### Gaps

- No supported preOBD discovery handshake, firmware identification protocol, or real-board Revline capture was established here. Pin version/document revision and leave profiles opt-in unless a documented positive identity becomes available.

## Does Driver Identification lead to a product feature?

### Takeaway

The reusable part today is offline replay and validation under missing or noisy telemetry. The repository offers insufficient evidence for using driver identification in Revline.

### Cited Findings

- The linked project studies supervised identification from labelled vehicle time series. Its script reads a local dataset and model file, drops the `Trip` and `Car_Id` columns, constructs 16-row windows with 50% overlap, then shuffles and randomly splits the windows. As implemented, adjacent windows may share raw records across train/test. A test normalization function also fits its scaler on the test set. The local path and load call are visible in the supplied script, and the repository top-level listing does not include those files. [Research repository](https://github.com/Abeni18/Deep-LSTM-for-Driver-Identification-) · [Script](https://github.com/Abeni18/Deep-LSTM-for-Driver-Identification-/blob/master/main.py#L22-L142)
- Revline already supports structured recorded drives and CSV interchange. [Drive-session implementation](https://github.com/walladanger/Revline/blob/main/packages/obd_core/lib/src/session/drive_session.dart)

### Inferences

- Prioritize fixtures for resampling, adapter dropouts, stale/invalid data and multi-source timestamp alignment through recorded-drive replay. These improve diagnostics without introducing driver identity inference.
- If driver classification is ever an expressly requested research objective, collect voluntary labelled trips, split by whole trip before windowing and by vehicle/route as required for the intended generalization, fit preprocessing on training data, report unknown-driver and false-match rates, and compare with simple baselines.

### Gaps

- No reproduction of the linked paper's metrics was performed. The script's procedure cannot establish generalization to a different vehicle, route, adapter, or Revline's polling rates.
