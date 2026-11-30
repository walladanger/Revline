# iCarsoft VCI traces of the owner's cars (2026-11-29)

Source: `I:\CAR SOFTWARE\iCarsoft OBD2\DataLog\*.bin` on the PC, written by the owner's iCarsoft / CarApp tablet
(SN PD404…, DIAG_APP V10.37, VAG VDB V34.30, code V25.081) while it scanned his 2014 Audi A5 8T and 2014 VW CC.
They are complete VCI traces: every frame sent and received, protocol switches, CAN filters, module names and part
numbers. The raw traces stay on the PC (they contain both VINs); `tools/icarsoft_fixtures.py` turns them into the
redacted fixtures in `packages/obd_core/test/fixtures/`.

## What is in them

| Trace | Car | What iCarsoft did | Used for |
|---|---|---|---|
| `AUDI_SCN…0001` | A5 | Auto Scan, 18 modules answered (5 UDS, 13 TP2.0), engine DTCs | module map, TP2.0 module fixtures |
| `VW_TBC…0005` | CC | Full scan, 23 modules answered (10 UDS, 13 TP2.0) | module map, TP2.0 module fixtures |
| `VW_SCN…0006` | CC | Engine *View Data*: 3 TP2.0 channels, 3,965 KWP2000 exchanges (ident, group list, 30+ measuring groups with the engine running, fault list) | `vag_tp20_cc_engine.json.gz` |
| `VW_SCN…0003/0004` | CC | Short engine sessions | — |
| `VW_CMC…0001` | CC | Clear all codes: probes every address over TP2.0, UDS and K-line (KWP2000 `82 10 F1 1A 9B` / `83 10 F1 22 F1 87`); nothing answered on any bus (ignition likely off) | reference only |

No SecurityAccess (0x27) anywhere; the fixture tool refuses a trace that has one. The immobiliser (25, TP2.0 0x14)
keeps only its part number.

## Why the module scan found 4 of 13 on the A5

Most modules on both cars speak VW TP2.0 (KWP2000 on CAN), not UDS. iCarsoft probes UDS on the published id first
(`22 F1 9E`), and when nothing answers opens a TP2.0 channel to the module's logical address and asks `1A 9B` (or
`22 F1 87`). An address can be UDS on
one car and TP2.0 on the other: 17 instrument cluster is UDS 0x714 on the CC, TP2.0 0x07 on the A5; 53 parking brake is
UDS 0x752 on the A5, TP2.0 0x19 on the CC. The workshop address is not the TP2.0 address (15 airbag = 0x05, 44 power
steering = 0x09, 5F infotainment = 0x4D).

Added to `vagUdsModules` from the traces: 37 (0x76C), 53 (0x752), 55 (0x754), 65 (0x70B), 75 (0x767), 77 (0x76B).
New `vagTp20Modules`: 22 logical addresses seen answering.

## VW TP2.0 as the CC engine does it

```
→ 200  01 C0 00 10 00 03 01      setup to logical 0x01: module picks its rx id, sends on 0x300
← 201  00 D0 00 03 40 07 01      OK: tester listens on 0x300, sends on 0x740
→ 740  A0 0F 8A FF 32 FF         parameters: block size 15, T1 100 ms, T3 5 ms
← 300  A1 0F 8A FF 4A FF
→ 740  A3                        channel test, every 300 ms (answered with A1 …)
→ 740  1x 00 02 1A 9B            KWP2000 ReadECUIdentification 0x9B (op 1 = last frame, ACK wanted)
← 300  Bx                        ACK (next sequence number)
← 300  2s 00 30 5A 9B 30 36 4A   reply, 48 bytes in 8 frames: first frame op 2 + length + 5 bytes, then 7 per frame,
…                                last frame op 1 (tester ACKs)
→ 740  …  82  /  A8              StopCommunication, disconnect
```

The module's sequence number advanced by exactly `1 + ceil((len − 5) / 7)` frames across all 3,962 consecutive replies,
which fixes the segmentation. Reply times: median 4.3 ms, 95 % under 5.1 ms, slowest 43.6 ms. Measuring groups 01, 02, 33
and 3C were polled ~900 times each (772 distinct answers for group 01), so the fixture plays real live data.
Fault memory: `18 00 FF 00` → `58 01 02 99 60` (P0299 turbo underboost); `18 02 FF 00` → `7F 18 12`.

The traced modules all answered `A1 0F 8A FF 4A FF` except the A5 gearbox (`A1 0F CA FF 54 FF`).

Some answers are a chain of messages: bit 7 of the length's first byte means another message follows in the same
transfer. The CC comfort module (46) answers `1A 9B` with 47 messages in one chain, the CC airbag (15) with 2.

## What Revline does with it (branch `feature/tp20-transport`)

- **TP2.0 through an ELM327:** `Tp20Channel` over `ElmCanPort` (`ATCAF0`, `ATH1`, `ATST19`, `ATSH` per frame, `ATCF 200` +
  `ATCM 700` until the setup answer, then `ATCRA` for the module's id; `ATCAF1`, `ATST64`, `ATAR` on release). The module
  scan asks every `vagTp20Modules` address that didn't answer over UDS, the way iCarsoft does, but reads only:
  `1A 9B` (else `22 F187 / F189 / F197`), `18 00 FF 00` (else `18 02 FF 00`), close.
- **K-line (the `BOSCH` / `KWP2000` protocol lines of the traces):** `KLinePort` + `Kw1281Session` /
  `KwpKLineSession`, for a KKL 409.1 cable. On the CC iCarsoft sent K-line KWP2000 requests (`1A 9B`, then `22 F1 87`)
  to 16 targets (Clear all codes) and 5 (full scan), with SAE-style header targets (engine 0x10, gearbox 0x1A, ABS 0x28, …) and about 2.6 s
  between switching to K-line and the first request (a 5-baud wake-up takes about that long). None answered, so the
  traces show neither the wake-up bytes nor which header target a module wants: Revline puts the 5-baud address there
  and falls back to the address-less header the keywords allow. The KW1281 side follows the protocol, not a trace.
- Tests replay the CC engine's 3,965 exchanges byte for byte through the simulator and through the ELM path, and find
  both cars' TP2.0 modules through the fake adapter.

## DataLog format

256-byte text header (`Brand`, `Function`, `Version(VDB)`, `Version(Code)`, `SN`, `UID`), then every byte except 0x00 and
0x81 XOR 0x81. Records: `u16 BE len | u16 BE seq | u32 BE µs timestamp | u8 type | body`.

| Type | Meaning |
|---|---|
| 0x01 | menu path (pairs of length-prefixed strings) |
| 0x02 / 0x12 | VIN |
| 0x21 / 0x23 | module name / part number or ODX name (written *after* the probe of that module) |
| 0x31 | protocol: `STUDS` (ISO-TP), `TP20`, `TP16`, `BOSCH` / `KWP2000` (K-line) |
| 0x32–0x3C, 0x43 | VCI line setup (baud, timing, CAN filter 0x38 = tx id, rx id) |
| 0x51 / 0x52 | tester → car / car → tester: `u8 sub` (0x1D / 0x1E frame, 0x05 app note such as `!!!Fail!!!`), `u16 BE n`, `u16 LE chan`, `u16 LE innerlen`, frame (the first fixture build read `u16 sub` + `u8 n` and skipped every record over 255 bytes). CAN frame = `u8 dlc, u32 LE id, data`; multi-frame messages are stored reassembled (TP2.0: first-frame header + 2 length bytes + whole payload; ISO-TP: PCI + payload). K-line frame = raw KWP2000 bytes. Body `02 00 00` = no answer |
| 0x56 | keep-alive setup: interval (ms) and the frame |

The timestamp sometimes jumps (a block of records about +4,080 s off, a restart at a new menu); the tools count such a
step as 1 ms.

The same tablet's databases (`MAKES\VAG\V34.30` …) are the CarApp dump already decoded in `obd-decode-project-vw`
(same serial number, same versions, identical file sizes): personal use only, never in this repo or the APK.
