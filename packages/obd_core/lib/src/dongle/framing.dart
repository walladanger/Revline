/// Binary-framed dongle wire codec.
///
/// Every message is wrapped in an HDLC/SLIP-style frame:
///
/// ```
/// frame = 0x0F  |  stuff( seed ++ xor(payload, seed) ++ crc16_lo ++ crc16_hi )  |  0x04
/// ```
///
/// - `0x0F` start-of-frame, `0x04` end-of-frame, `0x05` escape byte.
/// - Every payload is "encrypted" with a rolling XOR whose one-byte seed
///   (0x80..0xFF, MSB always set) is prepended. This is obfuscation, not
///   security — the seed travels with the message, so it is trivially
///   reversible. The dongle uses the same scheme for every command
///   (SetProtocol, SendRequest, IoControl), not just the secure-channel ones.
/// - CRC-16/CCITT (poly 0x1021, init 0, MSB-first) is computed over the
///   `[seed][xor-ed payload]` array and appended little-endian.
/// - Bytes 0x04/0x05/0x0F are escaped by prefixing 0x05.
library;

import 'dart:math';
import 'dart:typed_data';

final Random _rng = Random();

const int obdSof = 0x0F;
const int obdEof = 0x04;
const int obdEsc = 0x05;

/// CRC-16/CCITT-FALSE: poly 0x1021, init 0x0000, MSB-first, no reflection,
/// no final XOR. Check value for "123456789" is 0x31C3.
int crc16Ccitt(List<int> data) {
  var crc = 0;
  for (final byte in data) {
    for (var bit = 0; bit < 8; bit++) {
      final top = (crc >> 15) & 1;
      crc = (crc << 1) & 0xFFFF;
      if ((((byte >> (7 - bit)) & 1) ^ top) == 1) {
        crc ^= 0x1021;
      }
    }
    crc &= 0xFFFF;
  }
  return crc;
}

/// Rotate a byte right by one bit (wraps around), as used by the rolling XOR.
int _ror(int b) => ((b >> 1) | (b << 7)) & 0xFF;

/// XOR-[encrypt] [payload] with a rolling seed and prepend that seed.
///
/// [seed] may be supplied (0x80..0xFF) for reproducible tests; otherwise a
/// random one is chosen.
Uint8List obdEncrypt(List<int> payload, {int? seed}) {
  var s = seed ?? (0x80 | _rng.nextInt(0x80));
  final out = <int>[s];
  for (final b in payload) {
    out.add(b ^ s);
    s = _ror(s);
  }
  return Uint8List.fromList(out);
}

/// Inverse of [obdEncrypt]: the first byte is the seed, the rest is decrypted.
List<int> obdDecrypt(List<int> data) {
  if (data.isEmpty) return const [];
  var s = data[0] & 0xFF;
  final out = <int>[];
  for (var i = 1; i < data.length; i++) {
    out.add(data[i] ^ s);
    s = _ror(s);
  }
  return out;
}

/// Build a complete wire frame for [payload]: encrypt, CRC, stuff, wrap.
Uint8List obdFrame(List<int> payload, {int? seed}) {
  final encrypted = obdEncrypt(payload, seed: seed);
  final crc = crc16Ccitt(encrypted);
  final body = <int>[...encrypted, crc & 0xFF, (crc >> 8) & 0xFF];
  final out = <int>[obdSof];
  for (final b in body) {
    if (b == obdEof || b == obdEsc || b == obdSof) out.add(obdEsc);
    out.add(b);
  }
  out.add(obdEof);
  return Uint8List.fromList(out);
}

/// Incremental de-framer for the byte stream arriving on the notify
/// characteristic. Feeds bytes in; emits one complete raw frame (still
/// encrypted and CRC-terminated) for each `0x0F … 0x04` span seen.
class ObdFrameAssembler {
  final _buf = <int>[];
  bool _escaped = false;

  /// Feed [bytes] and return any complete frames this produced.
  List<Uint8List> feed(List<int> bytes) {
    final frames = <Uint8List>[];
    for (final b in bytes) {
      if (_escaped) {
        _escaped = false;
        _buf.add(b);
        continue;
      }
      if (b == obdEsc) {
        _escaped = true;
      } else if (b == obdEof) {
        if (_buf.isNotEmpty) frames.add(Uint8List.fromList(_buf));
        _buf.clear();
      } else if (b == obdSof) {
        _buf.clear();
      } else {
        _buf.add(b);
      }
    }
    return frames;
  }

  void reset() {
    _buf.clear();
    _escaped = false;
  }
}

/// Result of decoding one raw frame.
class ObdDecodedFrame {
  ObdDecodedFrame(this.payload, {required this.crcOk, required this.raw});
  final Uint8List payload;
  final bool crcOk;
  final Uint8List raw;
}

/// Decode one raw frame (the bytes between SOF and EOF, un-stuffed):
/// strip the trailing 2 CRC bytes (optionally verify) and un-XOR the payload.
///
/// Returns null when the frame is too short to be valid (fewer than 3 bytes:
/// the seed and the 2 CRC bytes; the payload may then be empty).
ObdDecodedFrame? obdDecodeFrame(List<int> frame, {bool verifyCrc = false}) {
  if (frame.length < 3) return null;
  final crcLo = frame[frame.length - 2] & 0xFF;
  final crcHi = frame[frame.length - 1] & 0xFF;
  final expected = (crcHi << 8) | crcLo;
  final body = frame.sublist(0, frame.length - 2);
  final crcOk = !verifyCrc || crc16Ccitt(body) == expected;
  // The app only checks whether the first byte has bit 7 set to decide if the
  // payload is XOR-ed. When set, decrypt and drop the seed; otherwise keep the
  // payload verbatim.
  final plain = (body[0] & 0x80) != 0 ? obdDecrypt(body) : body;
  return ObdDecodedFrame(Uint8List.fromList(plain), crcOk: crcOk, raw: Uint8List.fromList(frame));
}
