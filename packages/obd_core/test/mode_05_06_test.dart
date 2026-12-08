import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

ObdMessage _m(String ecu, List<int> data) => ObdMessage(ecu, Uint8List.fromList(data));

void main() {
  group('UAS scaling (J1979 Appendix E)', () {
    test('the checked ladder', () {
      expect(Uas.lookup(0x01).scale, 1);
      expect(Uas.lookup(0x02).scale, 0.1);
      expect(Uas.lookup(0x03).scale, 0.01);
      expect(Uas.lookup(0x04).scale, 0.001);
      expect(Uas.lookup(0x05).scale, closeTo(0.0000305, 1e-12));
      expect(Uas.lookup(0x06).scale, closeTo(0.000305, 1e-12));
      expect(Uas.lookup(0x07).scale, 0.25);
      expect(Uas.lookup(0x07).unit, 'rpm');
      expect(Uas.lookup(0x08).unit, 'km/h');
      expect(Uas.lookup(0x09).scale, 1);
    });

    test('every known scale matches the standard maximum (65535 x scale)', () {
      const maxByUas = {0x01: 65535.0, 0x02: 6553.5, 0x03: 655.35, 0x04: 65.535, 0x05: 1.999, 0x06: 19.988, 0x07: 16383.75, 0x08: 655.35, 0x09: 65535.0};
      maxByUas.forEach((id, max) {
        expect(Uas.lookup(id).scale * 65535, closeTo(max, 0.01), reason: 'UAS 0x$id');
      });
    });

    test('unknown and signed identifiers are reported, not guessed', () {
      final unknown = Uas.lookup(0x2A);
      expect(unknown.decoded, isFalse);
      expect(unknown.scale, 1, reason: 'raw counts, no invented conversion');
      expect(unknown.scalingText, contains('not in Revline'));

      final signed = Uas.lookup(0x81);
      expect(signed.decoded, isFalse);
      expect(signed.label, contains('Signed'));
    });
  });

  group('Mode 06 on CAN (J1979 6.6)', () {
    test('decodes the standard oxygen-sensor example', () {
      // Table 162: 46 01 | STID 01 | UASID 0A | 1632 counts x3.
      final r = parseMode06([_m('7E8', [0x46, 0x01, 0x01, 0x0A, 0x06, 0x60, 0x06, 0x60, 0x06, 0x60])], monitorId: 0x01);
      expect(r, hasLength(1));
      expect(r.single.monitorId, 0x01);
      expect(r.single.testId, 0x01);
      expect(r.single.uasId, 0x0A);
      expect(r.single.value, 1632);
      expect(r.single.minLimit, 1632);
      expect(r.single.maxLimit, 1632);
      expect(r.single.passed, isTrue);
      expect(r.single.scaling.decoded, isFalse, reason: 'UAS 0x0A is not in the checked ladder');
    });

    test('one message can carry several 8-byte test records', () {
      final r = parseMode06([
        _m('7E8', [
          0x46, 0x21, // SID, monitor 0x21 (catalyst bank 1)
          0x01, 0x01, 0x00, 0x64, 0x00, 0x00, 0x01, 0xF4, // 100 in [0,500]
          0x02, 0x07, 0x0B, 0xB8, 0x00, 0x00, 0x07, 0xD0, // 3000 in [0,2000] -> fail
        ])
      ], monitorId: 0x21);
      expect(r, hasLength(2));
      expect(r[0].passed, isTrue);
      expect(r[1].testId, 0x02);
      expect(r[1].uasId, 0x07);
      expect(r[1].scaledValue, 750);
      expect(r[1].scaledMax, 500);
      expect(r[1].passed, isFalse, reason: '3000 counts is over the 2000-count max');
    });

    test('trailing pad bytes are trimmed, not parsed as a record', () {
      final r = parseMode06([_m('7E8', [0x46, 0x01, 0x01, 0x01, 0x00, 0x0A, 0x00, 0x00, 0x00, 0x64, 0x00, 0x00])], monitorId: 0x01);
      expect(r, hasLength(1));
      expect(r.single.value, 10);
      expect(r.single.maxLimit, 100);
    });

    test('another monitor id and negative answers are ignored', () {
      final r = parseMode06([
        _m('7E8', [0x46, 0x02, 0x01, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x02]),
        _m('7E8', [0x7F, 0x06, 0x12]),
      ], monitorId: 0x01);
      expect(r, isEmpty);
    });

    test('supported-monitor bitmap uses the Mode 01 bit order', () {
      // MID 0x00 block; 0xC0 => MIDs 0x01, 0x02 supported.
      expect(parseSupportedMonitors([_m('7E8', [0x46, 0x00, 0xC0, 0x00, 0x00, 0x00])], base: 0x00, can: true), {0x01, 0x02});
      // Non-CAN has the filler byte before the bitmap.
      expect(parseSupportedMonitors([_m('48 6B 10', [0x46, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00])], base: 0x00, can: false), {0x01, 0x02});
    });
  });

  group('Mode 06 on K-line / J1850 (J1979 5.6)', () {
    test('single limit, component id and the limit-type bit', () {
      final r = parseMode06NonCan([_m('48 6B 10', [0x46, 0x21, 0x81, 0x00, 0x96, 0x00, 0x4B])], testId: 0x21);
      expect(r, hasLength(1));
      expect(r.single.value, 150);
      expect(r.single.limit, 75);
      expect(r.single.componentId, 0x01);
      expect(r.single.limitIsMinimum, isTrue);
      expect(r.single.passed, isTrue);
      expect(r.single.limitText, 'min 75');
    });

    test('bit 7 clear means the limit is a maximum', () {
      final r = parseMode06NonCan([_m('48 6B 10', [0x46, 0x21, 0x02, 0x01, 0x00, 0x00, 0x96])], testId: 0x21);
      expect(r.single.componentId, 0x02);
      expect(r.single.limitIsMinimum, isFalse);
      expect(r.single.passed, isFalse, reason: '256 is above the max 150');
    });
  });

  group('Mode 05 (J1979 5.5)', () {
    test('the standard oxygen-sensor example', () {
      final r = parseMode05([_m('48 6B 10', [0x45, 0x05, 0x01, 0x12, 0x00, 0x19])], testId: 0x05, sensor: 1);
      expect(r.single.value, 18);
      expect(r.single.minLimit, 0);
      expect(r.single.maxLimit, 25);
      expect(r.single.passed, isTrue);
      expect(r.single.testName, 'Rich to lean sensor switch time');
    });

    test('constant test ids carry no limits', () {
      final r = parseMode05([_m('48 6B 10', [0x45, 0x01, 0x01, 0x60])], testId: 0x01, sensor: 1);
      expect(r.single.hasLimits, isFalse);
      expect(r.single.passed, isTrue);
      expect(r.single.testName, contains('threshold voltage'));
    });

    test('supported-TID bitmap', () {
      // TIDs 0x01 and 0x05: bit0 and bit4 of the first data byte.
      expect(parseMode05Tids([_m('48 6B 10', [0x45, 0x00, 0x01, 0x88, 0x00, 0x00, 0x00])], sensor: 1), {0x01, 0x05});
    });

    test('a sensor mismatch is ignored', () {
      expect(parseMode05([_m('48 6B 10', [0x45, 0x05, 0x02, 0x12])], testId: 0x05, sensor: 1), isEmpty);
    });
  });

  group('client guards', () {
    test('Mode 05 is refused on CAN, Mode 06 TID reads too', () async {
      final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 1)));
      await client.connect();
      expect(() => client.readMode05Results(0x05, 1), throwsStateError);
      expect(() => client.readMode05Tids(1), throwsStateError);
      expect(() => readMode06TestId(client.session, 0x21), throwsStateError);
      await client.disconnect();
    });

    test('a car that ignores Mode 06 yields an empty monitor list, not an error', () async {
      final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 1)));
      await client.connect();
      final ids = await client.discoverMode06Monitors(timeout: const Duration(milliseconds: 40));
      expect(ids, isEmpty);
      await client.disconnect();
    });
  });
}
