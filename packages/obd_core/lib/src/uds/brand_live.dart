/// Read a pack's manufacturer live values (`22 <DID>`) from the control
/// modules they live in.
///
/// Read-only by construction: the only services sent are
/// [readBrandLiveServices]: `22` (read data by identifier) and `10 03` / `10 01`
/// (enter and leave the extended diagnostic session) for rows that declare
/// `session: 03`. Nothing is written, and no security access is requested.
library;

import '../elm/elm_response.dart';
import '../elm/elm_session.dart';
import '../log/rev_log.dart';
import 'brand_pack.dart';
import 'generic_scan.dart';
import 'uds_services.dart';

final _log = RevLog.of('modules');

/// The UDS services [readBrandLive] may send.
const readBrandLiveServices = {0x10, 0x22};

/// One read of a [BrandLivePid].
class BrandLiveReading {
  BrandLiveReading(this.pid, {this.value, this.text, this.nrc, this.error});

  final BrandLivePid pid;

  /// Scaled value (null when the read failed).
  final double? value;

  /// State text for enumeration rows.
  final String? text;

  /// Negative response code when the module refused (0x31 out of range,
  /// 0x22 conditions not correct, 0x33 security access denied …).
  final int? nrc;

  /// Why nothing came back (no answer, short payload, session refused …).
  final String? error;

  bool get ok => value != null;

  @override
  String toString() => ok
      ? 'BrandLiveReading(${pid.name}: ${text ?? value} ${pid.unit})'
      : 'BrandLiveReading(${pid.name}: ${nrc != null ? 'NRC ${nrc!.toRadixString(16)}' : error})';
}

/// Read [rows] over 11-bit CAN UDS, one control module at a time, and return
/// one [BrandLiveReading] per row in the order given.
///
/// Rows without their own `tx` go to [fallback] (default: the engine,
/// 7E0 → 7E8). Rows that declare a session are read after the module's
/// default-session rows, inside one `10 <session>` … `10 01` bracket per
/// module. The adapter is put back on functional OBD addressing at the end.
Future<List<BrandLiveReading>> readBrandLive(
  ElmSession s,
  List<BrandLivePid> rows, {
  GenericUdsTarget fallback = const GenericUdsTarget(0x7E0, 0x7E8, 'Engine control'),
  Duration timeout = const Duration(milliseconds: 1500),
}) async {
  if (!s.protocol.isCan) {
    throw StateError('Pack live values need CAN; ${s.protocol.description} is not');
  }
  if (s.protocol.is29Bit) {
    throw StateError('Pack live values support 11-bit CAN cars only');
  }

  Future<void> at(String c) => s.send(c, checkErrors: false, timeout: const Duration(seconds: 2));
  String h(int v, int w) => v.toRadixString(16).toUpperCase().padLeft(w, '0');

  // Group by module, keeping the caller's order of first appearance.
  final byModule = <(int, int), List<int>>{};
  for (var i = 0; i < rows.length; i++) {
    final p = rows[i];
    final key = (p.tx ?? fallback.tx, p.tx == null ? fallback.rx : p.rx!);
    byModule.putIfAbsent(key, () => []).add(i);
  }

  final out = List<BrandLiveReading?>.filled(rows.length, null);

  Future<BrandLiveReading> readOne(BrandLivePid p) async {
    final req = '22${h(p.did, 4)}';
    try {
      final msgs = await s.request(req, timeout: timeout);
      int? nrc;
      for (final m in msgs) {
        final d = m.data;
        if (d.length >= 3 && d[0] == 0x62 && ((d[1] << 8) | d[2]) == p.did) {
          final payload = d.sublist(3);
          final v = p.decode(payload);
          if (v == null) return BrandLiveReading(p, error: 'Answer too short (${payload.length} bytes)');
          return BrandLiveReading(p, value: v, text: p.decodeText(payload));
        }
        if (d.length >= 3 && d[0] == 0x7F && d[1] == 0x22 && d[2] != 0x78) nrc = d[2];
      }
      if (nrc != null) return BrandLiveReading(p, nrc: nrc, error: udsNrcText(nrc));
      return BrandLiveReading(p, error: 'No answer');
    } on ElmException catch (e) {
      return BrandLiveReading(p, error: e.toString());
    }
  }

  Future<bool> session(int sub) async {
    try {
      final msgs = await s.request('10${h(sub, 2)}', timeout: timeout);
      return msgs.any((m) => m.data.length >= 2 && m.data[0] == 0x50 && m.data[1] == sub);
    } on ElmException {
      return false;
    }
  }

  try {
    await at('ATFCSD300000');
    await at('ATFCSM1');
    for (final MapEntry(key: (tx, rx), value: idx) in byModule.entries) {
      await at('ATSH${h(tx, 3)}');
      await at('ATCRA${h(rx, 3)}');
      await at('ATFCSH${h(tx, 3)}');

      final plain = [for (final i in idx) if (rows[i].session == null || rows[i].session == 0x01) i];
      for (final i in plain) {
        out[i] = await readOne(rows[i]);
      }

      final sessions = <int, List<int>>{};
      for (final i in idx) {
        final sub = rows[i].session;
        if (sub != null && sub != 0x01) sessions.putIfAbsent(sub, () => []).add(i);
      }
      for (final MapEntry(key: sub, value: list) in sessions.entries) {
        if (sub != 0x03) {
          for (final i in list) {
            out[i] = BrandLiveReading(rows[i], error: 'Session ${h(sub, 2)} is not allowed for live values');
          }
          continue;
        }
        if (!await session(sub)) {
          for (final i in list) {
            out[i] = BrandLiveReading(rows[i], error: 'Module did not enter session ${h(sub, 2)}');
          }
          continue;
        }
        try {
          for (final i in list) {
            out[i] = await readOne(rows[i]);
          }
        } finally {
          await session(0x01);
        }
      }
      _log.fine('pack live ${h(tx, 3)}: ${idx.where((i) => out[i]?.ok ?? false).length}/${idx.length} read');
    }
  } finally {
    await at('ATSH7DF');
    await at('ATCRA');
    await at('ATFCSM0');
    await at('ATAR');
  }

  return [for (var i = 0; i < rows.length; i++) out[i] ?? BrandLiveReading(rows[i], error: 'Not read')];
}
