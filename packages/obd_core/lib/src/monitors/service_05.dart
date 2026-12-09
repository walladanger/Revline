/// SAE J1979 Service $05 — oxygen sensor monitoring test results.
///
/// Non-CAN only. J1979 §6.5: “Service $05 is not supported for CAN. The
/// functionality of service $05 is implemented in service $06.” So CAN cars
/// use [readMode06] instead, and this file refuses to send the request there.
///
/// Wire format (§5.5, tables 55–58):
/// * request `05 <TID> <sensor#>`;  `<sensor#>` is 1-based (1 = Bank 1
///   Sensor 1, as in the standard's example `05 05 01`);
/// * request `05 00 <sensor#>` returns the supported-TID bitmap for that
///   sensor;
/// * response `45 <TID> <sensor#> <value> [<min> <max>]` — one byte per
///   numeric field, and the two limits are omitted for the constant TIDs
///   `$01–$04`.
library;

import '../elm/elm_response.dart';
import '../elm/elm_session.dart';
import '../pids/pid_table.dart';

/// One oxygen-sensor test result.
class Mode05Record {
  const Mode05Record({
    required this.ecu,
    required this.testId,
    required this.sensor,
    required this.value,
    this.minLimit,
    this.maxLimit,
  });

  final String ecu;
  final int testId;

  /// 1-based oxygen sensor number (1 = Bank 1 Sensor 1).
  final int sensor;

  final int value;

  /// Null for the constant test ids `$01–$04`, whose limits are not sent.
  final int? minLimit;
  final int? maxLimit;

  bool get hasLimits => minLimit != null && maxLimit != null;

  bool get passed => !hasLimits || (value >= minLimit! && value <= maxLimit!);

  String get testText => 'TID 0x${testId.toRadixString(16).toUpperCase().padLeft(2, '0')}';

  /// Standardised oxygen-sensor test names (J1979 §6.6.3.3, table 157).
  String get testName => mode05TestName(testId);

  @override
  String toString() => 'Mode05Record($testText sensor $sensor = $value'
      '${hasLimits ? ' in [$minLimit,$maxLimit]' : ''})';
}

/// Names of the standardised test ids used by both $05 and $06.
String mode05TestName(int tid) => switch (tid) {
      0x01 => 'Rich to lean sensor threshold voltage (constant)',
      0x02 => 'Lean to rich sensor threshold voltage (constant)',
      0x03 => 'Low sensor voltage for switch time (constant)',
      0x04 => 'High sensor voltage for switch time (constant)',
      0x05 => 'Rich to lean sensor switch time',
      0x06 => 'Lean to rich sensor switch time',
      0x07 => 'Minimum sensor voltage for test cycle',
      0x08 => 'Maximum sensor voltage for test cycle',
      0x09 => 'Time between sensor transitions',
      0x0A => 'Sensor period',
      0x0B => 'EWMA misfire counts, last 10 driving cycles',
      0x0C => 'EWMA misfire counts, last 10 driving cycles (all cylinders)',
      _ => 'Test 0x${tid.toRadixString(16).toUpperCase().padLeft(2, '0')}',
    };

/// Decode a `05 00 <sensor#>` supported-TID answer.
Set<int> parseMode05Tids(List<ObdMessage> msgs, {required int sensor}) {
  final out = <int>{};
  for (final m in msgs) {
    final d = m.data;
    if (d.length < 7 || d[0] != 0x45 || d[1] != 0x00 || d[2] != sensor) continue;
    out.addAll(decodeSupportedPids(0x00, d.sublist(3)));
  }
  return out;
}

/// Decode a `05 <TID> <sensor#>` answer.
List<Mode05Record> parseMode05(List<ObdMessage> msgs, {required int testId, required int sensor}) {
  final out = <Mode05Record>[];
  for (final m in msgs) {
    final d = m.data;
    if (d.length < 4 || d[0] != 0x45 || d[1] != testId || d[2] != sensor) continue;
    out.add(Mode05Record(
      ecu: m.ecu,
      testId: testId,
      sensor: sensor,
      value: d[3],
      minLimit: d.length > 5 ? d[4] : null,
      maxLimit: d.length > 5 ? d[5] : null,
    ));
  }
  return out;
}

/// Supported test ids for one oxygen sensor (`05 00 <sensor>`).
Future<Set<int>> readMode05SupportedTids(ElmSession s, int sensor, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  _requireNonCan(s, 'Mode 05');
  final req = '0500${sensor.toRadixString(16).toUpperCase().padLeft(2, '0')}';
  final msgs = await s.request(req, timeout: timeout);
  return parseMode05Tids(msgs, sensor: sensor);
}

/// One test result for one sensor (`05 <TID> <sensor>`).
Future<List<Mode05Record>> readMode05(
  ElmSession s,
  int testId,
  int sensor, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  _requireNonCan(s, 'Mode 05');
  final req = '05${testId.toRadixString(16).toUpperCase().padLeft(2, '0')}'
      '${sensor.toRadixString(16).toUpperCase().padLeft(2, '0')}';
  final msgs = await s.request(req, timeout: timeout);
  return parseMode05(msgs, testId: testId, sensor: sensor);
}

void _requireNonCan(ElmSession s, String what) {
  if (s.protocol.isCan) {
    throw StateError('$what is not supported on CAN (J1979 §6.5); '
        'use Mode 06 instead');
  }
}
