import 'kline_port.dart';

const kw1281PilotPart = '030906032E';
const kw1281PilotGroup = 2;

bool isKw1281PilotModule(String address, String? part) =>
    address == '01' &&
    part?.toUpperCase().replaceAll(RegExp(r'[\s-]+'), '') == kw1281PilotPart;

typedef Kw1281Measurement = ({
  String label,
  double? value,
  String unit,
  (int, int, int) raw,
});

/// The published group 002 fixture for ECU 030-906-032E.
/// https://www.blafusel.de/obd/obd2_kw1281.html
List<Kw1281Measurement> decodeKw1281PilotGroup(List<(int, int, int)> fields) {
  if (fields.isEmpty) return const [];
  if (fields.length != 4)
    throw KLineException('KW1281: expected four measuring values');

  const expectedFormats = [1, 33, 15, 18];
  const labels = ['Engine speed', 'Percentage', 'Duration', 'Pressure'];
  return [
    for (var index = 0; index < fields.length; index++)
      _decode(fields[index], expectedFormats[index], labels[index], index),
  ];
}

Kw1281Measurement _decode(
  (int, int, int) field,
  int expected,
  String label,
  int index,
) {
  final (format, a, b) = field;
  if (format != expected) {
    return (label: 'Field ${index + 1}', value: null, unit: '', raw: field);
  }
  final (value, unit) = switch (format) {
    1 => (0.2 * a * b, 'rpm'),
    33 => (a == 0 ? 100.0 * b : 100.0 * b / a, '%'),
    15 => (0.01 * a * b, 'ms'),
    18 => (0.04 * a * b, 'mbar'),
    _ => (null, ''),
  };
  return (label: label, value: value, unit: unit, raw: field);
}
