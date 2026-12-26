#!/usr/bin/env python3
"""Decode a Bluetooth HCI snoop capture of an OBDeleven 2 dongle into the
binary framed protocol Revline speaks (packages/obd_core/lib/src/dongle).

This tool is the Phase-1 front end: it turns the missing "successful official
app" capture (see docs/research/obdeleven2-ble.md) into a readable transcript so
the real SetProtocol / init / pairing exchange can be diffed against
`dongle_session.dart` and `framing.dart`.

It mirrors the Dart codec in `framing.dart` exactly:

    frame = 0x0F | stuff( seed ++ xor(payload, seed) ++ crc16_lo ++ crc16_hi ) | 0x04

  - 0x0F start-of-frame, 0x04 end-of-frame, 0x05 escape byte.
  - rolling XOR seed (0x80..0xFF, bit 7 always set), rotated right one bit per
    payload byte (obfuscation, not security).
  - CRC-16/CCITT-FALSE: poly 0x1021, init 0x0000, MSB-first, no reflection,
    no final XOR. Check value for "123456789" is 0x31C3.
  - bytes 0x04 / 0x05 / 0x0F are escaped by prefixing 0x05.

Usage:
  python tools/obdeleven_hci_decode.py capture.btsnoop          # decoded transcript
  python tools/obdeleven_hci_decode.py capture.btsnoop --raw    # + raw ATT/SMP hex
  python tools/obdeleven_hci_decode.py --selftest               # verify the codec
"""

import argparse
import random
import struct
import sys

SOF, EOF, ESC = 0x0F, 0x04, 0x05

# --------------------------------------------------------------------------
# Codec (must match framing.dart byte-for-byte)
# --------------------------------------------------------------------------


def ror(b: int) -> int:
    return ((b >> 1) | (b << 7)) & 0xFF


def crc16_ccitt(data) -> int:
    crc = 0
    for byte in data:
        for bit in range(8):
            top = (crc >> 15) & 1
            crc = (crc << 1) & 0xFFFF
            if (((byte >> (7 - bit)) & 1) ^ top) == 1:
                crc ^= 0x1021
        crc &= 0xFFFF
    return crc


def encrypt(payload, seed: int = None) -> bytes:
    if seed is None:
        seed = random.SystemRandom().randint(0x80, 0xFF)
    s = seed
    out = bytearray([s])
    for b in payload:
        out.append(b ^ s)
        s = ror(s)
    return bytes(out)


def decrypt(data) -> list:
    if not data:
        return []
    s = data[0] & 0xFF
    out = []
    for i in range(1, len(data)):
        out.append(data[i] ^ s)
        s = ror(s)
    return out


def frame(payload, seed: int = None) -> bytes:
    enc = encrypt(payload, seed=seed)
    crc = crc16_ccitt(enc)
    body = list(enc) + [crc & 0xFF, (crc >> 8) & 0xFF]
    out = [SOF]
    for b in body:
        if b in (EOF, ESC, SOF):
            out.append(ESC)
        out.append(b)
    out.append(EOF)
    return bytes(out)


def decode_frame(raw, verify_crc=True):
    """Return (payload, crc_ok) for one un-stuffed frame, or None if too short."""
    if len(raw) < 3:
        return None
    crc_lo = raw[-2] & 0xFF
    crc_hi = raw[-1] & 0xFF
    expected = (crc_hi << 8) | crc_lo
    body = raw[:-2]
    crc_ok = (not verify_crc) or crc16_ccitt(body) == expected
    if (body[0] & 0x80) != 0:
        plain = decrypt(body)
    else:
        plain = list(body)
    return plain, crc_ok


class Assembler:
    """Incremental SLIP/HDLC de-framer, matching ObdFrameAssembler."""

    def __init__(self):
        self.buf = []
        self.escaped = False

    def feed(self, data) -> list:
        frames = []
        for b in data:
            if self.escaped:
                self.escaped = False
                self.buf.append(b)
            elif b == ESC:
                self.escaped = True
            elif b == EOF:
                if self.buf:
                    frames.append(bytes(self.buf))
                self.buf = []
            elif b == SOF:
                self.buf = []
            else:
                self.buf.append(b)
        return frames


# --------------------------------------------------------------------------
# btsnoop parsing
# --------------------------------------------------------------------------

def parse_btsnoop(path):
    """Return (datalink, [(flags, ts_us, hci_packet_bytes), ...])."""
    with open(path, 'rb') as f:
        data = f.read()
    if len(data) < 16 or data[:8] != b'btsnoop\x00':
        raise SystemExit('not a btsnoop file (bad magic); export from Wireshark as btsnoop')
    version, datalink = struct.unpack('>II', data[8:16])
    if datalink != 1001:
        print('note: datalink type %d (expected 1001 = HCI UART); results may be off' % datalink)
    offset = 16
    packets = []
    while offset + 24 <= len(data):
        orig_len, incl_len, flags, drops, ts = struct.unpack('>IIIIQ', data[offset:offset + 24])
        offset += 24
        pkt = data[offset:offset + incl_len]
        offset += incl_len
        packets.append((flags, ts, pkt))
    return version, packets


# ATT opcodes we care about
ATT = {
    0x12: 'WRITE_REQ',
    0x52: 'WRITE_CMD',
    0x1B: 'NOTIFY',
    0x1D: 'INDICATE',
}

# Security Manager (SMP) opcodes. The OBDeleven 2 "six-digit PIN" is BLE
# pairing, so these show whether it bonds (and with MITM / Secure Connections).
SMP = {
    0x01: 'PAIRING_REQUEST',
    0x02: 'PAIRING_RESPONSE',
    0x03: 'PAIRING_CONFIRM',
    0x04: 'PAIRING_RANDOM',
    0x05: 'PAIRING_FAILED',
    0x06: 'ENCRYPTION_INFO',
    0x07: 'MASTER_ID',
    0x08: 'IDENTITY_INFO',
    0x09: 'IDENTITY_ADDR',
    0x0A: 'SIGNING_INFO',
    0x0B: 'SECURITY_REQUEST',
    0x0C: 'PUBLIC_KEY',
    0x0D: 'DHKEY_CHECK',
    0x0E: 'KEYPRESS_NOTIFY',
}


def smp_label(p):
    """Human-readable meaning of an SMP PDU, including the pairing mode."""
    if not p:
        return 'SMP (empty)'
    op = p[0]
    name = SMP.get(op, 'SMP_0x%02X' % op)
    if op in (0x01, 0x02) and len(p) >= 6:
        io = p[1]
        auth = p[3]
        bonding = (auth & 0x03) != 0
        mitm = bool(auth & 0x04)     # 0x04 = MITM (passkey/confirm)
        sc = bool(auth & 0x08)       # 0x08 = LE Secure Connections
        return '%s ioCap=0x%02X bonding=%s mitm=%s sc=%s' % (name, io, bonding, mitm, sc)
    return name


def extract_att(packets):
    """Return a chronological list of (rel_ms, dir, kind, handle, value) events.

    dir: '+' = phone -> dongle (write), '-' = dongle -> phone (notify/indicate).
    kind: 'WRITE_CMD'/'WRITE_REQ'/'NOTIFY'/'INDICATE'/'SMP'.
    """
    events = []
    t0 = None
    for flags, ts, pkt in packets:
        if t0 is None:
            t0 = ts
        rel_ms = (ts - t0) / 1000.0
        if len(pkt) < 1:
            continue
        hci_type = pkt[0]
        if hci_type != 0x02:  # ACL data only
            continue
        if len(pkt) < 5:
            continue
        acl_len = pkt[3] | (pkt[4] << 8)
        l2cap = pkt[5:5 + acl_len]
        if len(l2cap) < 4:
            continue
        l2_len = l2cap[0] | (l2cap[1] << 8)
        cid = l2cap[2] | (l2cap[3] << 8)
        payload = l2cap[4:4 + l2_len]
        if not payload:
            continue
        received = bool(flags & 0x01)  # bit 0 set = host received (dongle -> phone)
        if cid == 0x0006:
            events.append((rel_ms, '-' if received else '+', 'SMP', 0, payload))
            continue
        if cid != 0x0004:
            continue
        opcode = payload[0]
        if opcode in ATT:
            name = ATT[opcode]
            handle = payload[1] | (payload[2] << 8)
            value = payload[3:]
            # Writes originate at the phone; notifications at the dongle.
            if name in ('WRITE_REQ', 'WRITE_CMD'):
                direction = '+'
            else:
                direction = '-'
            events.append((rel_ms, direction, name, handle, value))
    return events


def hexs(b):
    return ' '.join('%02X' % x for x in b)


# --------------------------------------------------------------------------
# Rendering
# --------------------------------------------------------------------------


def run(path, raw=False):
    version, packets = parse_btsnoop(path)
    events = extract_att(packets)

    writes = [e for e in events if e[2] in ('WRITE_REQ', 'WRITE_CMD')]
    notifs = [e for e in events if e[2] in ('NOTIFY', 'INDICATE')]
    smp = [e for e in events if e[2] == 'SMP']

    print('capture: %s' % path)
    print('btsnoop version %d, %d ACL packets' % (version, len(packets)))
    print('ATT writes=%d  notifications=%d  SMP=%d' % (len(writes), len(notifs), len(smp)))

    handles = {}
    for _, d, kind, h, v in events:
        handles.setdefault(h, set()).add((d, kind))

    print('\nATT handles seen:')
    for h in sorted(handles):
        roles = ', '.join(sorted('%s(%s)' % (kind, d) for d, kind in handles[h]))
        print('  0x%04X  %s' % (h, roles))

    print('\nBLE pairing (SMP) transcript:')
    if not smp:
        print('  (none)')
    for rel_ms, d, kind, h, v in smp:
        print('  %9.2f ms  %s %s  %s' % (rel_ms, d, smp_label(v), hexs(v)))

    # Reassemble frames per direction.
    tx = Assembler()
    rx = Assembler()
    tx_frames = []  # (rel_ms, raw_frame)
    rx_frames = []
    for rel_ms, d, kind, h, v in events:
        if kind == 'SMP':
            continue
        asm = tx if d == '+' else rx
        frames = asm.feed(v)
        for fr in frames:
            (rx_frames if d == '-' else tx_frames).append((rel_ms, fr))

    def dump_frames(title, frames):
        print('\n%s (%d frames):' % (title, len(frames)))
        for rel_ms, fr in frames:
            dec = decode_frame(fr)
            if dec is None:
                print('  %8.2f ms  raw=%s  (too short)' % (rel_ms, hexs(fr)))
                continue
            payload, crc_ok = dec
            flag = 'crc-ok' if crc_ok else 'CRC-MISMATCH'
            print('  %8.2f ms  raw=%s  -> %s  payload=[%s]' %
                  (rel_ms, hexs(fr), flag, hexs(payload)))

    dump_frames('phone -> dongle (decoded)', tx_frames)
    dump_frames('dongle -> phone (decoded)', rx_frames)

    if raw:
        print('\nRaw ATT/SMP transcript:')
        for rel_ms, d, kind, h, v in events:
            if kind == 'SMP':
                print('  %9.2f ms  %s %s  %s' % (rel_ms, d, smp_label(v), hexs(v)))
            else:
                print('  %9.2f ms  %s %-10s 0x%04X  %s' % (rel_ms, d, kind, h, hexs(v)))


# --------------------------------------------------------------------------
# Self-test against the Dart test vectors (dongle_framing_test.dart and
# dongle_capture_test.dart)
# --------------------------------------------------------------------------


def selftest():
    ok = True

    def check(name, got, want):
        nonlocal ok
        good = got == want
        ok = ok and good
        print('  [%s] %s' % ('PASS' if good else 'FAIL', name))
        if not good:
            print('        got  %s' % (got if isinstance(got, str) else hexs(got)))
            print('        want %s' % (want if isinstance(want, str) else hexs(want)))

    print('self-test')
    check('crc16_ccitt("123456789")', crc16_ccitt(b'123456789'), 0x31C3)
    check('encrypt([20,02],0x80)', encrypt([0x20, 0x02], seed=0x80), bytes([0x80, 0xA0, 0x42]))
    check('encrypt(long-coding,0x80)',
          encrypt([0x21, 0x03, 0x00, 0x22, 0x06, 0x00], seed=0x80),
          bytes([0x80, 0xA1, 0x43, 0x20, 0x32, 0x0E, 0x04]))
    check('frame([20,02],0x80)',
          frame([0x20, 0x02], seed=0x80),
          bytes([0x0F, 0x80, 0xA0, 0x42, 0xA2, 0x4E, 0x04]))
    check('frame(long-coding,0x80)',
          frame([0x21, 0x03, 0x00, 0x22, 0x06, 0x00], seed=0x80),
          bytes([0x0F, 0x80, 0xA1, 0x43, 0x20, 0x32, 0x0E, 0x05, 0x04, 0xCB, 0x05, 0x0F, 0x04]))

    # Round-trip: frame -> assembler (byte at a time) -> decode.
    payload = [0x21, 0x03, 0x00, 0x22, 0x06, 0x00]
    a = Assembler()
    got = []
    for b in frame(payload, seed=0x91):
        got.extend(a.feed([b]))
    dec = decode_frame(got[0]) if got else None
    check('round-trip payload', (dec[0] if dec else None), payload)

    # The three real captured OBDeleven 2 bring-up fragments from
    # dongle_capture_test.dart. Decode them the way Revline would.
    print('\ndecode of the three captured bring-up fragments:')
    for i, raw in enumerate([[0x0F, 0xF6, 0x01, 0x46, 0xA9, 0x04],
                             [0x0F, 0xFD, 0x01, 0xBC, 0x75, 0x04],
                             [0x0F, 0xA0, 0x01, 0x5F, 0x0D, 0x04]]):
        a = Assembler()
        frames = a.feed(raw)
        fr = frames[0] if frames else None
        dec = decode_frame(fr) if fr else None
        if dec is None:
            print('  capture %d: no frame' % i)
        else:
            payload, crc_ok = dec
            print('  capture %d: frame=%s crc=%s payload=[%s]' %
                  (i, hexs(fr), 'ok' if crc_ok else 'MISMATCH', hexs(payload)))

    print('\n%s' % ('all passed' if ok else 'FAILURES PRESENT'))
    return 0 if ok else 1


def main(argv):
    p = argparse.ArgumentParser(description='Decode an OBDeleven 2 btsnoop capture.')
    p.add_argument('capture', nargs='?', help='path to btsnoop_hci.log')
    p.add_argument('--raw', action='store_true', help='also print raw ATT/SMP bytes')
    p.add_argument('--selftest', action='store_true', help='verify the codec and exit')
    args = p.parse_args(argv)
    if args.selftest:
        return selftest()
    if not args.capture:
        p.error('a capture path or --selftest is required')
    run(args.capture, raw=args.raw)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
