/// SAE J1979 Service $06 — on-board monitoring test results.
///
/// Two wire layouts, both read-only:
///
/// **CAN / ISO 15765-4** (J1979 §6.6, tables 153–161):
/// * request `06 <OBDMID>` for one monitor, `06 00`, `06 20` … for the
///   supported-monitor bitmaps;
/// * response `46 <OBDMID> [<TID> <UASID> <V> <V> <MIN> <MIN> <MAX> <MAX>]…`.
///   Each numeric field is a fixed 16-bit big-endian value (tables 159–161);
///   the UAS byte selects scaling, it does *not* change the width. A monitor
///   with several tests sends several eight-byte records.
///
/// **Non-CAN** (ISO 9141-2, ISO 14230-4, J1850; §5.6, tables 66–71):
/// * request `06 <TID>`;
/// * response `46 <TID> [<CID> <V> <V> <LIMIT> <LIMIT>]…` where bit 7 of the
///   Component ID says whether the single limit is a minimum (1) or maximum
///   (0). There is no UASID and only one limit.
///
/// Reading these services never changes vehicle state.
library;

import '../elm/elm_response.dart';
import '../elm/elm_session.dart';
import '../pids/pid_table.dart';
import 'uas.dart';

/// What both wire layouts have in common, so a screen can list them together.
abstract interface class Mode06TestResult {
  String get ecu;
  int get testId;
  int get value;
  bool get passed;
}

/// One test record from a CAN monitor.
class Mode06Record implements Mode06TestResult {
  const Mode06Record({
    required this.ecu,
    required this.monitorId,
    required this.testId,
    required this.uasId,
    required this.value,
    required this.minLimit,
    required this.maxLimit,
  });

  final String ecu;

  /// On-Board Diagnostic Monitor ID ($01–$FF).
  final int monitorId;

  /// Standardised or manufacturer-defined Test ID.
  final int testId;

  /// Unit and Scaling ID byte.
  final int uasId;

  /// Raw 16-bit counts as sent by the ECU.
  final int value;
  final int minLimit;
  final int maxLimit;

  Uas get scaling => Uas.lookup(uasId);

  /// Test value in physical units when the scaling ID is known.
  double get scaledValue => value * scaling.scale;
  double get scaledMin => minLimit * scaling.scale;
  double get scaledMax => maxLimit * scaling.scale;

  /// J1979 table 159: pass when the value lies within the limits.
  bool get passed => value >= minLimit && value <= maxLimit;

  /// Text for the monitor id, e.g. `OBDMID 0x21`.
  String get monitorText => '0x${monitorId.toRadixString(16).toUpperCase().padLeft(2, '0')}';
  String get testText => 'TID 0x${testId.toRadixString(16).toUpperCase().padLeft(2, '0')}';

  @override
  String toString() => 'Mode06Record($monitorText $testText $value in [$minLimit,$maxLimit] uas=0x'
      '${uasId.toRadixString(16).toUpperCase().padLeft(2, '0')})';
}

/// One test record from a non-CAN module (K-line / J1850).
class Mode06NonCanRecord implements Mode06TestResult {
  const Mode06NonCanRecord({
    required this.ecu,
    required this.testId,
    required this.componentId,
    required this.value,
    required this.limit,
    required this.limitIsMinimum,
  });

  final String ecu;
  final int testId;

  /// Manufacturer component identifier (bank/sensor/etc.).
  final int componentId;

  final int value;

  /// The single limit; compare per [limitIsMinimum].
  final int limit;
  final bool limitIsMinimum;

  bool get passed => limitIsMinimum ? value >= limit : value <= limit;

  String get limitText => limitIsMinimum ? 'min $limit' : 'max $limit';

  @override
  String toString() => 'Mode06NonCanRecord(TID 0x${testId.toRadixString(16).toUpperCase().padLeft(2, '0')} '
      'component 0x${componentId.toRadixString(16).toUpperCase().padLeft(2, '0')} '
      'value $value $limitText)';
}

/// Drop trailing pad bytes (0x00 / 0xAA) until [body] divides into [width].
List<int> _trimPadding(List<int> body, int width) {
  final out = List<int>.of(body);
  while (out.isNotEmpty && out.length % width != 0 && (out.last == 0x00 || out.last == 0xAA)) {
    out.removeLast();
  }
  return out;
}

bool _isPositive(List<int> d, int service) => d.isNotEmpty && d[0] == service + 0x40;

/// Decode a supported-monitor bitmap answer (`46 <base> …`, and on non-CAN
/// `46 <base> <filler> …`).
Set<int> parseSupportedMonitors(List<ObdMessage> msgs, {required int base, required bool can}) {
  final out = <int>{};
  final offset = can ? 2 : 3;
  for (final m in msgs) {
    final d = m.data;
    if (d.length < offset + 1 || !_isPositive(d, 0x06) || d[1] != base) continue;
    out.addAll(decodeSupportedPids(base, d.sublist(offset)));
  }
  return out;
}

/// Decode a CAN `06 <OBDMID>` answer.
List<Mode06Record> parseMode06(List<ObdMessage> msgs, {required int monitorId}) {
  final out = <Mode06Record>[];
  for (final m in msgs) {
    final d = m.data;
    if (d.length < 10 || !_isPositive(d, 0x06) || d[1] != monitorId) continue;
    final body = _trimPadding(d.sublist(2), 8);
    for (var i = 0; i + 8 <= body.length; i += 8) {
      out.add(Mode06Record(
        ecu: m.ecu,
        monitorId: monitorId,
        testId: body[i],
        uasId: body[i + 1],
        value: body[i + 2] << 8 | body[i + 3],
        minLimit: body[i + 4] << 8 | body[i + 5],
        maxLimit: body[i + 6] << 8 | body[i + 7],
      ));
    }
  }
  return out;
}

/// Decode a non-CAN `06 <TID>` answer.
List<Mode06NonCanRecord> parseMode06NonCan(List<ObdMessage> msgs, {required int testId}) {
  final out = <Mode06NonCanRecord>[];
  for (final m in msgs) {
    final d = m.data;
    if (d.length < 7 || !_isPositive(d, 0x06) || d[1] != testId) continue;
    // One record is CID + 2-byte value + 2-byte limit (J1979 table 69).
    final body = _trimPadding(d.sublist(2), 5);
    for (var i = 0; i + 5 <= body.length; i += 5) {
      final cid = body[i];
      out.add(Mode06NonCanRecord(
        ecu: m.ecu,
        testId: testId,
        componentId: cid & 0x7F,
        value: body[i + 1] << 8 | body[i + 2],
        limit: body[i + 3] << 8 | body[i + 4],
        limitIsMinimum: cid & 0x80 != 0,
      ));
    }
  }
  return out;
}

/// Walk `06 00`, `06 20`, `06 40` … and return the supported monitor/test ids.
///
/// Continuous ranges stop as soon as a range is not answered; a gap is only
/// followed once, because some ECUs support `$C1–$FF` without `$41–$C0`.
Future<Set<int>> readSupportedMonitors(
  ElmSession s, {
  Duration timeout = const Duration(milliseconds: 700),
}) async {
  final can = s.protocol.isCan;
  final out = <int>{};
  var misses = 0;
  for (var base = 0x00; base <= 0xC0; base += 0x20) {
    try {
      final msgs = await s.request('06${base.toRadixString(16).toUpperCase().padLeft(2, '0')}', timeout: timeout);
      final found = parseSupportedMonitors(msgs, base: base, can: can);
      if (found.isEmpty) {
        if (++misses > 1) break;
        continue;
      }
      misses = 0;
      out.addAll(found);
    } on ElmException catch (e) {
      if (!e.isBenign && e.kind != ElmErrorKind.timeout) rethrow;
      if (++misses > 1) break;
    }
  }
  return out;
}

/// Read every test record of one monitor.
///
/// CAN: `monitorId` is an OBDMID. Non-CAN: the same argument is a TID, so this
/// returns [] for a K-line car unless [monitorId] is a test id.
Future<List<Mode06TestResult>> readMode06Raw(
  ElmSession s,
  int monitorId, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final req = '06${monitorId.toRadixString(16).toUpperCase().padLeft(2, '0')}';
  final msgs = await s.request(req, timeout: timeout);
  if (s.protocol.isCan) return parseMode06(msgs, monitorId: monitorId);
  return parseMode06NonCan(msgs, testId: monitorId);
}

/// Read one CAN monitor's test records.
Future<List<Mode06Record>> readMode06(
  ElmSession s,
  int monitorId, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  if (!s.protocol.isCan) {
    throw StateError('Mode 06 monitors are addressed by OBDMID on CAN; '
        '${s.protocol.description} uses Test IDs — call readMode06TestId');
  }
  final msgs = await s.request('06${monitorId.toRadixString(16).toUpperCase().padLeft(2, '0')}', timeout: timeout);
  return parseMode06(msgs, monitorId: monitorId);
}

/// Read one non-CAN Test ID's records.
Future<List<Mode06NonCanRecord>> readMode06TestId(
  ElmSession s,
  int testId, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  if (s.protocol.isCan) {
    throw StateError('Non-CAN Mode 06 uses Test IDs; CAN addresses OBDMIDs — call readMode06');
  }
  final msgs = await s.request('06${testId.toRadixString(16).toUpperCase().padLeft(2, '0')}', timeout: timeout);
  return parseMode06NonCan(msgs, testId: testId);
}

/// Read every supported monitor (CAN) or test id (non-CAN), best effort.
Future<List<Mode06TestResult>> readAllMode06(
  ElmSession s, {
  Duration discoverTimeout = const Duration(milliseconds: 700),
  Duration readTimeout = const Duration(seconds: 2),
}) async {
  final ids = await readSupportedMonitors(s, timeout: discoverTimeout);
  final out = <Mode06TestResult>[];
  for (final id in ids.toList()..sort()) {
    try {
      out.addAll(await readMode06Raw(s, id, timeout: readTimeout));
    } on ElmException catch (e) {
      if (!e.isBenign && e.kind != ElmErrorKind.timeout) rethrow;
    }
  }
  return out;
}
