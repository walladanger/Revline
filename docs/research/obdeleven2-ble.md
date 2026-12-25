# OBDeleven 2 — BLE capture & decoding (Phase 1)

Goal: recover the OBDeleven 2's real BLE handshake so Revline's
`obd_core/src/dongle` client can drive the hardware. The missing input is a
**successful official-app capture** — the three fragments already in
`dongle_capture_test.dart` only prove a link and framing, not the handshake.

## What we already know (validated)

- The **framing codec is correct.** `tools/obdeleven_hci_decode.py --selftest`
  reproduces the Dart vectors in `dongle_framing_test.dart` exactly, and the
  three real captured bring-up fragments decode with **CRC ok**:
  - `0F F6 01 46 A9 04` → payload `[F7]`
  - `0F FD 01 BC 75 04` → payload `[FC]`
  - `0F A0 01 5F 0D 04` → payload `[A1]`

  Those single-byte payloads are **not** the `[0x20 0x00]` SetProtocol ack
  `dongle_session.dart` waits for. So the framing (SOF/EOF/escape + rolling XOR
  + CRC16-CCITT) is right; the **command/handshake layer** is what's missing.

## 1. Capture the official app (Android HCI snoop)

1. On an Android phone: **Settings → Developer options → Enable Bluetooth HCI
   snoop log** (turn it on), then reboot the phone.
2. Run the official **OBDeleven** app against the car, on any account tier.
   Capture a real session, including the device **pairing / 6-digit PIN** step
   if it re-pairs, plus:
   - connect + full module scan,
   - read some live data,
   - (if available) one coding or adaptation view.
3. Pull the log. The file is `btsnoop_hci.log` at
   `/data/misc/bluetooth/logs/btsnoop_hci.log` (root), or via
   **Developer options → Bug report** (the zip contains it), or an app such as
   "Bluetooth HCI snoop log" on the Play Store.

## 2. Decode it

```
python tools\obdeleven_hci_decode.py btsnoop_hci.log          # transcript
python tools\obdeleven_hci_decode.py btsnoop_hci.log --raw    # + raw ATT/SMP hex
```

The output gives, in order:
- the ATT handles and their roles (writes vs notifications — confirm `ffe3`/`ffe4`),
- the **SMP pairing transcript** (decoded: bonding, MITM, Secure Connections — this is
  the "six-digit PIN" step and the likely "device-specific exchange"),
- the reassembled + decoded frames in each direction, with CRC status.

If the phone produces a `.cfa` or pcapng instead of btsnoop, open it in
**Wireshark** and export as "btsnoop" (`File → Export Specified Packets…`,
format "btsnoop"). Then feed that file to the tool.

## 3. What to look for

- The **first** dongle→phone bytes after connect (the "hello").
- The exact bytes the app sends to select a protocol (is it really `0x20 …`?),
  and the exact acknowledgement.
- Whether there's an app-level auth/PIN exchange before any diagnostic command.
- Which protocol ids (`0x20 <id>`) the app actually uses for a scan vs live data
  vs coding, and the `0x21` request framing for a coding/adaptation write.

## 4. Outcome

Diff the real transcript against `dongle_session.dart` / `vag_uds.dart` and fix
the command layer. Add the captured exchange as a replay fixture, then verify a
live Revline↔dongle connect. See the main plan for the full workstreams
(W3 bus sniff, W4 TP2.0 writes + seed-key + auto-mileage).
