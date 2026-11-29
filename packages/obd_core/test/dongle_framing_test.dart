import 'dart:convert';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// Known-answer vectors for the binary-dongle framing codec, cross-checked
/// against the CRC-16/XMODEM check value and hand-computed frames.
void main() {
  group('crc16Ccitt', () {
    test('matches CRC-16/XMODEM (init 0) check value', () {
      expect(crc16Ccitt(ascii.encode('123456789')), 0x31C3);
    });
  });

  group('obdEncrypt', () {
    test('rolling-XOR with a fixed seed', () {
      expect(obdEncrypt([0x20, 0x02], seed: 0x80),
          equals([0x80, 0xA0, 0x42]));
      expect(obdEncrypt([0x21, 0x03, 0x00, 0x22, 0x06, 0x00], seed: 0x80),
          equals([0x80, 0xA1, 0x43, 0x20, 0x32, 0x0E, 0x04]));
    });

    test('seed always has bit 7 set', () {
      for (var i = 0; i < 200; i++) {
        expect(obdEncrypt(const [1, 2, 3])[0] & 0x80, isNot(0));
      }
    });
  });

  group('obdFrame', () {
    test('SetProtocol frame (no stuffing)', () {
      expect(obdFrame([0x20, 0x02], seed: 0x80),
          equals([0x0F, 0x80, 0xA0, 0x42, 0xA2, 0x4E, 0x04]));
    });

    test('long-coding read frame (stuffs 0x04 and 0x0F)', () {
      expect(
        obdFrame([0x21, 0x03, 0x00, 0x22, 0x06, 0x00], seed: 0x80),
        equals([
          0x0F, 0x80, 0xA1, 0x43, 0x20, 0x32, 0x0E, 0x05, 0x04, 0xCB, 0x05,
          0x0F, 0x04,
        ]),
      );
    });
  });

  group('round-trip', () {
    test('frame -> assembler -> decode recovers the payload', () {
      final payload = [0x21, 0x03, 0x00, 0x22, 0x06, 0x00];
      final frame = obdFrame(payload, seed: 0x80);
      final assembler = ObdFrameAssembler();
      final frames = assembler.feed(frame);
      expect(frames, hasLength(1));
      final decoded = obdDecodeFrame(frames.single);
      expect(decoded, isNotNull);
      expect(decoded!.payload, equals(payload));
    });

    test('assembler handles a frame split across arbitrary boundaries', () {
      final payload = List<int>.generate(80, (i) => i & 0xFF);
      final frame = obdFrame(payload, seed: 0x91);
      final assembler = ObdFrameAssembler();
      final frames = <Uint8List>[];
      // Feed one byte at a time.
      for (final b in frame) {
        frames.addAll(assembler.feed([b]));
      }
      expect(frames, hasLength(1));
      final decoded = obdDecodeFrame(frames.single);
      expect(decoded, isNotNull);
      expect(decoded!.payload, equals(payload));
    });

    test('assembler drops a stray partial frame on SOF', () {
      final assembler = ObdFrameAssembler();
      final frame = obdFrame([0x20, 0x02], seed: 0x80);
      final frames = assembler.feed([0x0F, 0x11, 0x22, 0x0F, ...frame]);
      expect(frames, hasLength(1));
      expect(obdDecodeFrame(frames.single)!.payload, equals([0x20, 0x02]));
    });
  });

  group('obdDecodeFrame', () {
    test('returns null for short frames', () {
      expect(obdDecodeFrame(const []), isNull);
      expect(obdDecodeFrame(const [0x80]), isNull);
      expect(obdDecodeFrame(const [0x80, 0x00]), isNull);
    });

    test('decrypts and drops the seed', () {
      // A hand-built raw frame: [0x20, 0x02] encrypted with seed 0x80 gives
      // 80 A0 42, CRC 0x4EA2 -> A2 4E.
      final decoded = obdDecodeFrame(const [0x80, 0xA0, 0x42, 0xA2, 0x4E]);
      expect(decoded, isNotNull);
      expect(decoded!.payload, equals([0x20, 0x02]));
      expect(decoded.crcOk, isTrue);
    });
  });
}
