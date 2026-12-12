import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// ISO 15765-2 consecutive-frame sequence checks, ported from the behaviour
/// of obd2_kit's frame parser. A gap, repeat or reorder must never be
/// stitched into a "complete" message: that is how a corrupt VIN or module
/// reply would reach the UI.
String _h(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');

/// Splits [payload] into headered ISO-TP lines as an ELM prints them.
List<String> _isoTp(String id, List<int> payload) {
  if (payload.length <= 7) return ['$id ${_h([payload.length, ...payload])}'];
  final lines = ['$id ${_h([0x10 | (payload.length >> 8), payload.length & 0xFF, ...payload.sublist(0, 6)])}'];
  var seq = 1;
  for (var i = 6; i < payload.length; i += 7, seq++) {
    final end = i + 7 > payload.length ? payload.length : i + 7;
    final chunk = [...payload.sublist(i, end)];
    while (chunk.length < 7) {
      chunk.add(0xAA);
    }
    lines.add('$id ${_h([0x20 | (seq & 0xF), ...chunk])}');
  }
  return lines;
}

List<ObdMessage> _parse(List<String> lines) =>
    parseMessages(lines, protocol: ObdProtocol.can11_500, headers: true);

void main() {
  final vin = [0x49, 0x02, 0x01, ...'WVWBN7AN7EE512345'.codeUnits];

  group('headered ISO-TP sequence', () {
    test('in-order frames still reassemble', () {
      final m = _parse(_isoTp('7E8', vin));
      expect(m.single.data, vin);
    });

    test('a skipped consecutive frame drops that ECU message', () {
      final lines = _isoTp('7E8', vin)..removeAt(1); // lose 21
      final m = _parse(lines);
      expect(m.where((x) => x.ecu == '7E8'), isEmpty);
    });

    test('a repeated consecutive frame drops that ECU message', () {
      final lines = _isoTp('7E8', vin);
      lines.insert(2, lines[1]); // 21 twice
      expect(_parse(lines).where((x) => x.ecu == '7E8'), isEmpty);
    });

    test('swapped consecutive frames drop that ECU message', () {
      final lines = _isoTp('7E8', vin);
      final t = lines[1];
      lines[1] = lines[2];
      lines[2] = t;
      expect(_parse(lines).where((x) => x.ecu == '7E8'), isEmpty);
    });

    test('a broken sequence on one ECU does not affect another ECU', () {
      final good = _isoTp('7E9', vin);
      final bad = _isoTp('7E8', vin)..removeAt(1);
      final lines = [bad[0], good[0], bad[1], good[1], good[2]];
      final m = _parse(lines);
      expect(m.where((x) => x.ecu == '7E8'), isEmpty);
      expect(m.singleWhere((x) => x.ecu == '7E9').data, vin);
    });

    test('a new first frame after a broken sequence starts clean', () {
      final bad = _isoTp('7E8', vin)..removeAt(1);
      final m = _parse([...bad, ..._isoTp('7E8', vin)]);
      expect(m.single.data, vin);
    });

    test('sequence number wraps from F to 0', () {
      final payload = [0x49, 0x04, for (var i = 0; i < 128; i++) i & 0xFF];
      final lines = _isoTp('7E8', payload);
      expect(lines.any((l) => l.startsWith('7E8 20 ')), isTrue, reason: 'test must cross the wrap');
      expect(_parse(lines).single.data, payload);
    });

    test('in-order but incomplete messages are still emitted (unchanged behaviour)', () {
      final lines = _isoTp('7E8', vin)..removeLast();
      final m = _parse(lines);
      expect(m.single.data, vin.sublist(0, 13));
    });
  });

  group('headerless CAN auto-format index', () {
    test('in-order segments reassemble', () {
      final m = parseMessages(['014', '0: 49 02 01 57 56 57', '1: 42 4E 37 41 4E 37 45', '2: 45 35 31 32 33 34 35'],
          protocol: ObdProtocol.can11_500, headers: false);
      expect(String.fromCharCodes(m.single.data.sublist(3)), 'WVWBN7AN7EE512345');
    });

    test('a missing segment drops the message', () {
      final m = parseMessages(['014', '0: 49 02 01 57 56 57', '2: 45 35 31 32 33 34 35'],
          protocol: ObdProtocol.can11_500, headers: false);
      expect(m, isEmpty);
    });

    test('a repeated segment drops the message', () {
      final m = parseMessages(
          ['014', '0: 49 02 01 57 56 57', '1: 42 4E 37 41 4E 37 45', '1: 42 4E 37 41 4E 37 45', '2: 45 35 31 32 33 34 35'],
          protocol: ObdProtocol.can11_500, headers: false);
      expect(m, isEmpty);
    });

    test('segment index wraps from F to 0', () {
      final payload = [for (var i = 0; i < 7 * 18; i++) i & 0xFF];
      final lines = <String>[payload.length.toRadixString(16).padLeft(3, '0').toUpperCase()];
      for (var i = 0, seg = 0; i < payload.length; i += 7, seg++) {
        lines.add('${(seg & 0xF).toRadixString(16).toUpperCase()}: ${_h(payload.sublist(i, i + 7))}');
      }
      final m = parseMessages(lines, protocol: ObdProtocol.can11_500, headers: false);
      expect(m.single.data, payload);
    });
  });
}
