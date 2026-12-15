import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('KW1281 pilot measuring group', () {
    test('matches only the intended ECU and diagnostic address', () {
      expect(isKw1281PilotModule('01', '030-906-032 E'), isTrue);
      expect(isKw1281PilotModule('01', '030906032e'), isTrue);
      expect(isKw1281PilotModule('17', '030906032E'), isFalse);
      expect(isKw1281PilotModule('01', '030906032F'), isFalse);
      expect(isKw1281PilotModule('01', null), isFalse);
    });

    test('decodes the four formats with their units and preserves raw values', () {
      const fields = [(1, 100, 80), (33, 200, 100), (15, 100, 20), (18, 50, 100)];
      final values = decodeKw1281PilotGroup(fields);
      expect(values.map((v) => v.label), ['Engine speed', 'Percentage', 'Duration', 'Pressure']);
      expect(values.map((v) => v.unit), ['rpm', '%', 'ms', 'mbar']);
      expect(values.map((v) => v.value), [1600.0, 50.0, 20.0, 200.0]);
      expect(values.map((v) => v.raw), fields);
    });

    test('retains an unexpected format without assigning a misleading unit', () {
      final values = decodeKw1281PilotGroup([(99, 12, 34), (33, 0, 7), (15, 1, 1), (18, 1, 1)]);
      expect(values.first.label, 'Field 1');
      expect(values.first.value, isNull);
      expect(values.first.unit, isEmpty);
      expect(values.first.raw, (99, 12, 34));
      expect(values[1].value, 700.0);
    });

    test('accepts an empty response and rejects a partial group', () {
      expect(decodeKw1281PilotGroup([]), isEmpty);
      expect(() => decodeKw1281PilotGroup([(1, 2, 3)]), throwsA(isA<KLineException>()));
    });
  });
}
