/// Revline drive sessions (`.revline` files): one recorded drive with the car's
/// identity, codes, freeze frame and readiness alongside the live data.
///
/// The file is JSON Lines (UTF-8, one JSON object per line) so it is written as
/// the drive goes and a file cut short by a crash or a flat phone still opens:
///
///   {"revline":"session","format":1, ...header..., "channels":[...]}
///   {"s":0.512,"v":[812,0,21,null,12.41]}          sample: seconds, one value per channel
///   {"e":"link lost","s":31.2}                      event marker
///   {"k":"codes","s":40.0,"dtcs":[...]}             snapshot (identity, codes, freeze, readiness, modules)
///   {"end":true,"s":1510.2,"rows":15004}            written when recording stops
///
/// Values are stored in metric units as the car reports them; the viewer
/// converts for display. Sample lines start with `{"s"`, everything else with
/// its own key, so a quick scan can read the metadata without decoding samples.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../dtc.dart';
import '../obd_client.dart';
import '../pids/pid_table.dart';
import '../uds/module_scan.dart';
import '../vehicle/vin.dart';

const sessionFormat = 2;

/// How trustworthy one recorded value is (format 2, `"q"` codes).
enum CellQuality {
  fresh,
  stale,
  timeout,
  noData;

  int get code => index;

  /// The word written in the CSV quality column.
  String get csv => this == noData ? 'nodata' : name;

  static CellQuality fromCode(int c) => c >= 0 && c < values.length ? values[c] : fresh;
}

/// Quality of a whole drive, written in the end line (format 2).
class QualitySummary {
  const QualitySummary({required this.fresh, required this.lowSpells, required this.lowSeconds, this.worst});

  /// Share of recorded cells that were fresh, 0..1.
  final double fresh;
  final int lowSpells;
  final double lowSeconds;

  /// Channel key with the most cells that weren't fresh.
  final String? worst;

  Map<String, Object?> toJson() => {
        'fresh': _round(fresh, 4),
        'lowSpells': lowSpells,
        'lowSeconds': _round(lowSeconds, 1),
        if (worst != null) 'worst': worst,
      };

  static QualitySummary? fromJson(Object? j) {
    if (j is! Map) return null;
    return QualitySummary(
      fresh: (j['fresh'] as num?)?.toDouble() ?? 1,
      lowSpells: (j['lowSpells'] as num?)?.toInt() ?? 0,
      lowSeconds: (j['lowSeconds'] as num?)?.toDouble() ?? 0,
      worst: j['worst'] as String?,
    );
  }
}

/// One adapter message recorded with a System data drive.
class SessionTraffic {
  const SessionTraffic(this.s, this.dir, this.text, {this.ms});
  final double s;

  /// `>` sent, `<` received, `!` adapter note or error.
  final String dir;
  final String text;

  /// Reply time for a received line.
  final int? ms;
}
const sessionExtension = '.revline';

/// Key of the adapter-voltage channel (not a PID).
const voltageChannel = 'volt';

/// One recorded series.
class SessionChannel {
  const SessionChannel({
    required this.key,
    required this.name,
    required this.unit,
    this.pid,
    this.short,
    this.min,
    this.max,
    this.decimals = 1,
  });

  /// "0C" for Mode 01 PIDs, "1001" for computed values, "volt" for voltage.
  final String key;
  final int? pid;
  final String name;
  final String? short;
  final String unit;
  final double? min, max;
  final int decimals;

  String get label => short ?? name;

  /// The PID definition, when this is a PID channel stored in its metric unit.
  PidDef? get pidDef {
    final p = pid == null ? null : pidById[pid];
    return p != null && p.unit == unit ? p : null;
  }

  factory SessionChannel.forPid(PidDef p) => SessionChannel(
        key: pidKey(p.pid),
        pid: p.pid,
        name: p.name,
        short: p.short,
        unit: p.unit,
        min: p.min,
        max: p.max,
        decimals: p.decimals,
      );

  static const voltage = SessionChannel(key: voltageChannel, name: 'Adapter voltage', short: 'Voltage', unit: 'V', min: 10, max: 15, decimals: 2);

  static String pidKey(int pid) => pid.toRadixString(16).toUpperCase().padLeft(2, '0');

  Map<String, Object?> toJson() => {
        'key': key,
        if (pid != null) 'pid': pid,
        'name': name,
        if (short != null) 'short': short,
        'unit': unit,
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        'decimals': decimals,
      };

  factory SessionChannel.fromJson(Map<String, dynamic> j) => SessionChannel(
        key: j['key'] as String,
        pid: (j['pid'] as num?)?.toInt(),
        name: j['name'] as String? ?? j['key'] as String,
        short: j['short'] as String?,
        unit: j['unit'] as String? ?? '',
        min: (j['min'] as num?)?.toDouble(),
        max: (j['max'] as num?)?.toDouble(),
        decimals: (j['decimals'] as num?)?.toInt() ?? 1,
      );
}

/// Car identity as far as it is known.
class SessionCar {
  const SessionCar({this.vin, this.ecu, this.calId});
  final String? vin, ecu, calId;

  bool get isEmpty => (vin ?? '').isEmpty && (ecu ?? '').isEmpty && (calId ?? '').isEmpty;

  SessionCar merge(SessionCar o) => SessionCar(
        vin: _pick(o.vin, vin),
        ecu: _pick(o.ecu, ecu),
        calId: _pick(o.calId, calId),
      );

  static String? _pick(String? a, String? b) => (a ?? '').isNotEmpty ? a : b;

  Map<String, Object?> toJson() => {
        if ((vin ?? '').isNotEmpty) 'vin': vin,
        if ((ecu ?? '').isNotEmpty) 'ecu': ecu,
        if ((calId ?? '').isNotEmpty) 'calId': calId,
      };

  factory SessionCar.fromJson(Map<String, dynamic>? j) =>
      j == null ? const SessionCar() : SessionCar(vin: j['vin'] as String?, ecu: j['ecu'] as String?, calId: j['calId'] as String?);
}

class SessionAdapter {
  const SessionAdapter({this.name = '', this.kind = '', this.version = '', this.protocol = ''});
  final String name, kind, version, protocol;

  Map<String, Object?> toJson() => {'name': name, 'kind': kind, 'version': version, 'protocol': protocol};

  factory SessionAdapter.fromJson(Map<String, dynamic>? j) => j == null
      ? const SessionAdapter()
      : SessionAdapter(
          name: j['name'] as String? ?? '',
          kind: j['kind'] as String? ?? '',
          version: j['version'] as String? ?? '',
          protocol: j['protocol'] as String? ?? '',
        );
}

/// First line of a session file.
class SessionHeader {
  SessionHeader({
    required this.started,
    required this.channels,
    this.app = '',
    this.source = '',
    this.car = const SessionCar(),
    this.adapter = const SessionAdapter(),
    this.demo = false,
    this.format = sessionFormat,
    this.staleAfterMs,
    this.system = false,
  });

  final int format;
  final String app;

  /// Where it was recorded: "android", "windows", "linux" …, or "csv" for an imported CSV log.
  final String source;

  /// Local wall-clock start time.
  final DateTime started;
  final SessionCar car;
  final SessionAdapter adapter;
  final bool demo;
  final List<SessionChannel> channels;

  /// Age past which a value counted as stale (format 2).
  final int? staleAfterMs;

  /// Recorded with System data (adapter traffic and link stats).
  final bool system;

  Map<String, Object?> toJson() => {
        'revline': 'session',
        'format': format,
        'app': app,
        'source': source,
        'started': _isoLocal(started),
        'car': car.toJson(),
        'adapter': adapter.toJson(),
        'demo': demo,
        'units': 'metric',
        'channels': [for (final c in channels) c.toJson()],
        if (staleAfterMs != null) 'staleAfterMs': staleAfterMs,
        if (system) 'system': true,
      };

  factory SessionHeader.fromJson(Map<String, dynamic> j) {
    if (j['revline'] != 'session') throw const FormatException('Not a Revline session file');
    return SessionHeader(
      format: (j['format'] as num?)?.toInt() ?? 1,
      app: j['app'] as String? ?? '',
      source: j['source'] as String? ?? '',
      started: _parseLocal(j['started'] as String?) ?? DateTime.fromMillisecondsSinceEpoch(0),
      car: SessionCar.fromJson(j['car'] as Map<String, dynamic>?),
      adapter: SessionAdapter.fromJson(j['adapter'] as Map<String, dynamic>?),
      demo: j['demo'] as bool? ?? false,
      channels: [for (final c in (j['channels'] as List? ?? const [])) SessionChannel.fromJson(c as Map<String, dynamic>)],
      staleAfterMs: (j['staleAfterMs'] as num?)?.toInt(),
      system: j['system'] == true,
    );
  }
}

/// "2026-11-27T08:10:00.000-05:00": local time plus its UTC offset, so the
/// viewer shows the time the drive happened wherever the file is opened.
String _isoLocal(DateTime t) {
  final off = t.timeZoneOffset;
  final sign = off.isNegative ? '-' : '+';
  final m = off.inMinutes.abs();
  String two(int n) => n.toString().padLeft(2, '0');
  final base = DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second, t.millisecond).toIso8601String();
  return '$base$sign${two(m ~/ 60)}:${two(m % 60)}';
}

/// Keeps the recorded wall-clock time (drops the offset) so a drive at 08:10
/// still reads 08:10 on a PC in another time zone.
DateTime? _parseLocal(String? s) {
  if (s == null || s.length < 19) return null;
  final m = RegExp(r'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?)').firstMatch(s);
  return m == null ? null : DateTime.tryParse(m.group(1)!);
}

class SessionEvent {
  const SessionEvent(this.s, this.text);
  final double s;
  final String text;

  bool get isLinkLost => text.startsWith('link lost') || text.startsWith('gave up');
}

/// A point-in-time read stored with the drive.
class SessionSnapshot {
  SessionSnapshot(this.kind, this.s, this.data);
  final String kind;
  final double s;
  final Map<String, dynamic> data;
}

/// Snapshot kinds.
abstract final class SnapKind {
  static const identity = 'identity';
  static const codes = 'codes';
  static const freeze = 'freeze';
  static const readiness = 'readiness';
  static const modules = 'modules';
}

// ── encoding the things a drive carries ──

Map<String, Object?> encodeIdentity({String? vin, String? ecu, String? calId}) =>
    SessionCar(vin: vin, ecu: ecu, calId: calId).toJson();

Map<String, Object?> encodeCodes(List<Dtc> dtcs) => {
      'dtcs': [
        for (final d in dtcs) {'code': d.code, 'kind': d.kind.name, if (d.ecu.isNotEmpty) 'ecu': d.ecu},
      ],
    };

List<Dtc> decodeCodes(Map<String, dynamic> d) => [
      for (final x in (d['dtcs'] as List? ?? const []))
        Dtc(
          (x as Map)['code'] as String,
          DtcKind.values.firstWhere((k) => k.name == x['kind'], orElse: () => DtcKind.stored),
          ecu: x['ecu'] as String? ?? '',
        ),
    ];

Map<String, Object?> encodeFreeze(FreezeFrame f) => {
      if (f.triggerDtc != null) 'dtc': f.triggerDtc,
      'values': {for (final e in f.values.entries) SessionChannel.pidKey(e.key.pid): _round(e.value, e.key.decimals + 2)},
    };

FreezeFrame decodeFreeze(Map<String, dynamic> d) {
  final vals = <PidDef, double>{};
  for (final e in (d['values'] as Map? ?? const {}).entries) {
    final p = pidById[int.tryParse(e.key as String, radix: 16) ?? -1];
    if (p != null && e.value is num) vals[p] = (e.value as num).toDouble();
  }
  return FreezeFrame(d['dtc'] as String?, vals);
}

Map<String, Object?> encodeReadiness(MonitorStatus m) => {
      'mil': m.milOn,
      'dtcCount': m.dtcCount,
      'diesel': m.isDiesel,
      'monitors': {for (final e in m.monitors.entries) e.key: [e.value.$1, e.value.$2]},
    };

MonitorStatus decodeReadiness(Map<String, dynamic> d) => MonitorStatus(
      milOn: d['mil'] as bool? ?? false,
      dtcCount: (d['dtcCount'] as num?)?.toInt() ?? 0,
      isDiesel: d['diesel'] as bool? ?? false,
      monitors: {
        for (final e in (d['monitors'] as Map? ?? const {}).entries)
          e.key as String: ((e.value as List)[0] as bool, (e.value as List)[1] as bool),
      },
    );

Map<String, Object?> encodeModules(List<ModuleResult> mods) => {
      'modules': [
        for (final m in mods)
          {
            'address': m.module.address,
            'name': m.module.name,
            'tx': m.module.tx,
            'rx': m.module.rx,
            'present': m.present,
            if (m.transport != 'UDS') 'transport': m.transport,
            if (m.tp20 != null) 'tp20': m.tp20!.logical,
            if (m.channel != null) 'channel': m.channel,
            if (m.partNumber != null) 'part': m.partNumber,
            if (m.softwareVersion != null) 'sw': m.softwareVersion,
            if (m.hardwareNumber != null) 'hw': m.hardwareNumber,
            if (m.systemName != null) 'system': m.systemName,
            if (m.codingHex != null) 'coding': m.codingHex,
            if (m.note != null) 'note': m.note,
            'dtcs': [
              for (final d in m.dtcs)
                {'code': d.code, 'ftb': d.ftb, 'status': d.status, if (d.kwp) 'kwp': true, if (d.kw1281) 'kw1281': true},
            ],
          },
      ],
    };

List<ModuleResult> decodeModules(Map<String, dynamic> d) => [
      for (final x in (d['modules'] as List? ?? const []))
        () {
          final j = x as Map<String, dynamic>;
          final r = ModuleResult(UdsModule(j['address'] as String? ?? '', j['name'] as String? ?? '',
              (j['tx'] as num?)?.toInt() ?? 0, (j['rx'] as num?)?.toInt() ?? 0))
            ..present = j['present'] as bool? ?? false
            ..transport = j['transport'] as String? ?? 'UDS'
            ..tp20 = j['tp20'] == null
                ? null
                : Tp20Module(j['address'] as String? ?? '', j['name'] as String? ?? '', (j['tp20'] as num).toInt())
            ..channel = j['channel'] as String?
            ..partNumber = j['part'] as String?
            ..softwareVersion = j['sw'] as String?
            ..hardwareNumber = j['hw'] as String?
            ..systemName = j['system'] as String?
            ..codingHex = j['coding'] as String?
            ..note = j['note'] as String?;
          for (final e in (j['dtcs'] as List? ?? const [])) {
            final m = e as Map;
            r.dtcs.add(UdsDtc(m['code'] as String, (m['ftb'] as num?)?.toInt() ?? 0, (m['status'] as num?)?.toInt() ?? 0,
                kwp: m['kwp'] as bool? ?? false, kw1281: m['kw1281'] as bool? ?? false));
          }
          return r;
        }(),
    ];

double _round(double v, int decimals) {
  if (!v.isFinite) return v;
  final f = math.pow(10, decimals.clamp(0, 6)).toDouble();
  return (v * f).round() / f;
}

// ── writing ──

/// Writes one session as lines through [out] (the app supplies a file sink).
class SessionWriter {
  SessionWriter(this._out, this.header) {
    _out(jsonEncode(header.toJson()));
  }

  final void Function(String line) _out;
  final SessionHeader header;
  int rows = 0;
  double _last = 0;
  bool _ended = false;

  List<SessionChannel> get channels => header.channels;

  /// One sample; [values] lines up with [channels] (null = not read this cycle).
  /// [quality] marks each value; written only when one isn't fresh.
  void sample(double s, List<double?> values, {List<CellQuality>? quality}) {
    if (_ended) return;
    final v = <Object?>[
      for (var i = 0; i < channels.length; i++)
        i < values.length && values[i] != null && values[i]!.isFinite ? _round(values[i]!, channels[i].decimals + 2) : null,
    ];
    _last = s;
    rows++;
    final q = quality != null && quality.any((c) => c != CellQuality.fresh)
        ? ',"q":${jsonEncode([for (var i = 0; i < channels.length; i++) i < quality.length ? quality[i].code : 0])}'
        : '';
    _out('{"s":${_round(s, 3)},"v":${jsonEncode(v)}$q}');
  }

  /// One adapter message (System data drives).
  void traffic(double s, String dir, String text, {int? ms}) {
    if (_ended) return;
    _out(jsonEncode({'t': dir, 's': _round(s, 3), 'x': text, if (ms != null) 'ms': ms}));
  }

  void event(double s, String text) {
    if (_ended) return;
    _last = s;
    _out(jsonEncode({'e': text, 's': _round(s, 3)}));
  }

  void snapshot(double s, String kind, Map<String, Object?> data) {
    if (_ended) return;
    _out(jsonEncode({'k': kind, 's': _round(s, 3), ...data}));
  }

  void end([double? s, QualitySummary? quality]) {
    if (_ended) return;
    _ended = true;
    _out(jsonEncode({'end': true, 's': _round(s ?? _last, 3), 'rows': rows, if (quality != null) 'quality': quality.toJson()}));
  }
}

// ── reading ──

class DriveSession {
  DriveSession({
    required this.header,
    required this.t,
    required this.data,
    required this.events,
    required this.snapshots,
    required this.complete,
    this.skippedLines = 0,
    this.endS,
    this.quality,
    this.traffic = const [],
    this.qualitySummary,
  });

  final SessionHeader header;

  /// Per channel, one mark per sample; null when the file has no quality marks.
  final List<List<CellQuality>>? quality;

  /// Adapter traffic of a System data drive.
  final List<SessionTraffic> traffic;

  /// Saved with the end line (format 2).
  final QualitySummary? qualitySummary;

  bool get system => header.system;

  /// Time stamp of the end record (when recording stopped), if present.
  final double? endS;

  /// Sample times in seconds from the start.
  final Float64List t;

  /// One series per channel, same length as [t]; NaN where a channel wasn't read.
  final List<Float64List> data;
  final List<SessionEvent> events;
  final List<SessionSnapshot> snapshots;

  /// False when the end record is missing (recording cut short).
  final bool complete;
  final int skippedLines;

  List<SessionChannel> get channels => header.channels;
  int get length => t.length;
  double get duration {
    var d = math.max(endS ?? 0.0, t.isEmpty ? 0.0 : t.last);
    for (final e in events) {
      d = math.max(d, e.s);
    }
    return d;
  }

  int channelIndex(String key) => channels.indexWhere((c) => c.key == key);

  Float64List? series(String key) {
    final i = channelIndex(key);
    return i < 0 ? null : data[i];
  }

  /// Header identity merged with any identity read during the drive.
  SessionCar get car {
    var c = header.car;
    for (final s in snapshots.where((s) => s.kind == SnapKind.identity)) {
      c = c.merge(SessionCar.fromJson(s.data));
    }
    return c;
  }

  SessionSnapshot? latest(String kind) {
    SessionSnapshot? out;
    for (final s in snapshots) {
      if (s.kind == kind) out = s;
    }
    return out;
  }

  List<Dtc>? get codes {
    final s = latest(SnapKind.codes);
    return s == null ? null : decodeCodes(s.data);
  }

  FreezeFrame? get freezeFrame {
    final s = latest(SnapKind.freeze);
    return s == null ? null : decodeFreeze(s.data);
  }

  MonitorStatus? get readiness {
    final s = latest(SnapKind.readiness);
    return s == null ? null : decodeReadiness(s.data);
  }

  List<ModuleResult>? get modules {
    final s = latest(SnapKind.modules);
    return s == null ? null : decodeModules(s.data);
  }

  /// Index of the last sample at or before [s] (0 when before the first).
  int indexAt(double s) {
    var lo = 0, hi = t.length - 1;
    if (hi < 0) return 0;
    if (s <= t[0]) return 0;
    if (s >= t[hi]) return hi;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (t[mid] <= s) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// Nearest real value of channel [ci] to time [s], looking at most [within] seconds away.
  double? valueAt(int ci, double s, {double within = 2.0}) {
    if (t.isEmpty || ci < 0) return null;
    final d = data[ci];
    final i = indexAt(s);
    double? best;
    var bestDt = within;
    for (var j = i; j >= 0 && s - t[j] <= within; j--) {
      if (!d[j].isNaN) {
        if (s - t[j] <= bestDt) {
          best = d[j];
          bestDt = s - t[j];
        }
        break;
      }
    }
    for (var j = i + 1; j < t.length && t[j] - s <= bestDt; j++) {
      if (!d[j].isNaN) {
        best = d[j];
        break;
      }
    }
    return best;
  }

  /// Min / average / max of channel [ci] between [from] and [to] seconds.
  ChannelStats stats(int ci, [double from = double.negativeInfinity, double to = double.infinity]) {
    var lo = double.infinity, hi = double.negativeInfinity, sum = 0.0;
    var n = 0;
    if (ci >= 0 && t.isNotEmpty) {
      final d = data[ci];
      final a = from == double.negativeInfinity ? 0 : indexAt(from);
      for (var i = a; i < t.length && t[i] <= to; i++) {
        if (t[i] < from) continue;
        final v = d[i];
        if (v.isNaN) continue;
        lo = math.min(lo, v);
        hi = math.max(hi, v);
        sum += v;
        n++;
      }
    }
    return n == 0 ? const ChannelStats.empty() : ChannelStats(lo, sum / n, hi, n);
  }

  /// Parse a whole `.revline` file. Bad or truncated lines are skipped and counted.
  static DriveSession parse(String text) {
    final lines = const LineSplitter().convert(text);
    if (lines.isEmpty) throw const FormatException('Empty file');
    final header = SessionHeader.fromJson(jsonDecode(lines.first) as Map<String, dynamic>);
    final n = header.channels.length;
    final times = <double>[];
    final cols = [for (var i = 0; i < n; i++) <double>[]];
    final events = <SessionEvent>[];
    final snaps = <SessionSnapshot>[];
    var complete = false;
    double? endS;
    var skipped = 0;
    List<List<CellQuality>>? quality;
    final traffic = <SessionTraffic>[];
    QualitySummary? summary;
    for (var li = 1; li < lines.length; li++) {
      final line = lines[li];
      if (line.isEmpty) continue;
      try {
        final j = jsonDecode(line) as Map<String, dynamic>;
        final s = (j['s'] as num?)?.toDouble() ?? 0;
        if (j['v'] is List) {
          final v = j['v'] as List;
          final row = times.length;
          times.add(s);
          for (var i = 0; i < n; i++) {
            final x = i < v.length ? v[i] : null;
            cols[i].add(x is num ? x.toDouble() : double.nan);
          }
          final q = j['q'];
          if (q is List) {
            // Rows before the first mark were all fresh.
            quality ??= [for (var i = 0; i < n; i++) List<CellQuality>.filled(row, CellQuality.fresh, growable: true)];
            for (var i = 0; i < n; i++) {
              final c = i < q.length ? q[i] : 0;
              quality[i].add(CellQuality.fromCode(c is num ? c.toInt() : 0));
            }
          } else if (quality != null) {
            for (final col in quality) {
              col.add(CellQuality.fresh);
            }
          }
        } else if (j['e'] is String) {
          events.add(SessionEvent(s, j['e'] as String));
        } else if (j['k'] is String) {
          final data = Map<String, dynamic>.of(j)
            ..remove('k')
            ..remove('s');
          snaps.add(SessionSnapshot(j['k'] as String, s, data));
        } else if (j['end'] == true) {
          complete = true;
          endS = s;
          summary = QualitySummary.fromJson(j['quality']);
        } else if (j['t'] is String) {
          traffic.add(SessionTraffic(s, j['t'] as String, j['x'] as String? ?? '', ms: (j['ms'] as num?)?.toInt()));
        }
      } catch (_) {
        skipped++;
      }
    }
    return DriveSession(
      header: header,
      t: Float64List.fromList(times),
      data: [for (final c in cols) Float64List.fromList(c)],
      events: events,
      snapshots: snaps,
      complete: complete,
      skippedLines: skipped,
      endS: endS,
      quality: quality,
      traffic: traffic,
      qualitySummary: summary,
    );
  }

  /// Read a CSV log from Revline 0.1.x (time_s, "Label (unit)" columns, voltage, event).
  /// Values stay in the units they were written in; [started] comes from the file name.
  static DriveSession fromCsv(String text, {String fileName = '', DateTime? fallbackStart}) {
    final rows = const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty).map(_csvCells).toList();
    if (rows.isEmpty) throw const FormatException('Empty CSV');
    final head = rows.first;
    if (head.isEmpty || head.first.trim() != 'time_s') throw const FormatException('Not a Revline CSV log (no time_s column)');
    final eventCol = head.indexWhere((h) => h.trim() == 'event');
    final channels = <SessionChannel>[];
    final colIdx = <int>[];
    for (var i = 1; i < head.length; i++) {
      if (i == eventCol) continue;
      channels.add(_csvChannel(head[i]));
      colIdx.add(i);
    }
    final times = <double>[];
    final cols = [for (var i = 0; i < channels.length; i++) <double>[]];
    final events = <SessionEvent>[];
    var skipped = 0;
    for (final r in rows.skip(1)) {
      final s = double.tryParse(r.isEmpty ? '' : r[0]);
      if (s == null) {
        skipped++;
        continue;
      }
      final ev = eventCol >= 0 && eventCol < r.length ? r[eventCol].trim() : '';
      if (ev.isNotEmpty) {
        events.add(SessionEvent(s, ev));
        continue;
      }
      times.add(s);
      for (var c = 0; c < channels.length; c++) {
        final i = colIdx[c];
        cols[c].add(i < r.length ? (double.tryParse(r[i]) ?? double.nan) : double.nan);
      }
    }
    return DriveSession(
      header: SessionHeader(
        started: startFromFileName(fileName) ?? fallbackStart ?? DateTime.fromMillisecondsSinceEpoch(0),
        channels: channels,
        source: 'csv',
      ),
      t: Float64List.fromList(times),
      data: [for (final c in cols) Float64List.fromList(c)],
      events: events,
      snapshots: const [],
      complete: true,
      skippedLines: skipped,
    );
  }

  /// Export as a CSV in the 0.1.x layout ([convert] maps a metric value for display).
  String toCsv({String Function(SessionChannel c)? unitOf, double Function(SessionChannel c, double v)? convert}) {
    final b = StringBuffer();
    String esc(String s) => s.contains(',') || s.contains('"') ? '"${s.replaceAll('"', '""')}"' : s;
    b.writeln([
      'time_s',
      for (final c in channels) esc('${c.label} (${unitOf?.call(c) ?? c.unit})'),
      'event',
    ].join(','));
    var ei = 0;
    final evs = [...events]..sort((a, z) => a.s.compareTo(z.s));
    void flushEvents(double upTo) {
      while (ei < evs.length && evs[ei].s <= upTo) {
        b.writeln([evs[ei].s.toStringAsFixed(3), for (final _ in channels) '', esc(evs[ei].text)].join(','));
        ei++;
      }
    }

    for (var i = 0; i < t.length; i++) {
      flushEvents(t[i]);
      b.writeln([
        t[i].toStringAsFixed(3),
        for (var c = 0; c < channels.length; c++)
          data[c][i].isNaN
              ? ''
              : (convert?.call(channels[c], data[c][i]) ?? data[c][i]).toStringAsFixed(channels[c].decimals + 1),
        '',
      ].join(','));
    }
    flushEvents(double.infinity);
    return b.toString();
  }
}

class ChannelStats {
  const ChannelStats(this.min, this.avg, this.max, this.count);
  const ChannelStats.empty()
      : min = double.nan,
        avg = double.nan,
        max = double.nan,
        count = 0;
  final double min, avg, max;
  final int count;
  bool get isEmpty => count == 0;
}

/// "revline_20261127_081000.csv" / ".revline" → 2026-11-27 08:10:00.
DateTime? startFromFileName(String name) {
  final m = RegExp(r'(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})').firstMatch(name);
  if (m == null) return null;
  final p = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  return DateTime(p[0], p[1], p[2], p[3], p[4], p[5]);
}

/// File name for a drive that started at [t] ("revline_20261127_081000").
String sessionBaseName(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'revline_${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
}

/// Quick metadata for a library list, without decoding every sample.
class SessionSummary {
  const SessionSummary({
    required this.started,
    required this.duration,
    required this.channelCount,
    required this.car,
    required this.demo,
    required this.complete,
    required this.codeCount,
    required this.source,
    this.adapter = '',
    this.error,
    this.quality,
    this.system = false,
  });

  /// Recorded with System data (raw adapter traffic inside).
  final bool system;

  /// Saved quality of the drive (format 2); null for older drives.
  final QualitySummary? quality;

  final DateTime started;
  final double duration;
  final int channelCount;
  final SessionCar car;
  final bool demo;
  final bool complete;

  /// Codes in the last codes snapshot; null when codes were never read.
  final int? codeCount;
  final String source;
  final String adapter;

  /// Set when the file could not be read.
  final String? error;

  bool get isCsv => source == 'csv';

  /// Library grouping: one group per car.
  String get carKey {
    if (demo) return 'demo';
    final v = car.vin ?? '';
    if (v.isNotEmpty) return v.toUpperCase();
    return isCsv ? 'csv' : 'unknown';
  }

  /// "Volkswagen 2014 · WVWZZZ3CZEE123456", "Demo car", "Unknown car" …
  String get carLabel => carLabelFor(carKey, car.vin);

  static String carLabelFor(String key, String? vin) {
    switch (key) {
      case 'demo':
        return 'Demo car';
      case 'csv':
        return 'CSV logs (no car details)';
      case 'unknown':
        return 'Unknown car (no VIN read)';
    }
    final info = decodeVin(vin ?? key);
    final bits = [
      if (info.manufacturer.isNotEmpty && info.manufacturer != 'Unknown') info.manufacturer,
      if (info.modelYear != null) '${info.modelYear}',
    ];
    return bits.isEmpty ? key : '${bits.join(' ')} · $key';
  }

  static SessionSummary failed(DateTime started, String error) => SessionSummary(
        started: started,
        duration: 0,
        channelCount: 0,
        car: const SessionCar(),
        demo: false,
        complete: false,
        codeCount: null,
        source: '',
        error: error,
      );

  /// Scan a `.revline` file's text: header, snapshots and the last time stamp.
  static SessionSummary scan(String text) {
    final lines = const LineSplitter().convert(text);
    if (lines.isEmpty) throw const FormatException('Empty file');
    final header = SessionHeader.fromJson(jsonDecode(lines.first) as Map<String, dynamic>);
    var car = header.car;
    int? codes;
    var complete = false;
    double last = 0;
    QualitySummary? quality;
    for (var i = 1; i < lines.length; i++) {
      final l = lines[i];
      if (l.startsWith('{"k"') || l.startsWith('{"end"')) {
        try {
          final j = jsonDecode(l) as Map<String, dynamic>;
          if (j['end'] == true) {
            complete = true;
            quality = QualitySummary.fromJson(j['quality']);
          }
          if (j['k'] == SnapKind.identity) car = car.merge(SessionCar.fromJson(j));
          if (j['k'] == SnapKind.codes) codes = (j['dtcs'] as List? ?? const []).length;
        } catch (_) {}
      }
    }
    // Duration: the last line with a readable time stamp.
    for (var i = lines.length - 1; i > 0; i--) {
      final m = RegExp(r'"s":(-?[0-9.eE+-]+)').firstMatch(lines[i]);
      final v = m == null ? null : double.tryParse(m.group(1)!);
      if (v != null) {
        last = v;
        break;
      }
    }
    return SessionSummary(
      started: header.started,
      duration: last,
      channelCount: header.channels.length,
      car: car,
      demo: header.demo,
      complete: complete,
      codeCount: codes,
      source: header.source,
      adapter: header.adapter.name,
      quality: quality,
      system: header.system,
    );
  }

  /// Summary of an old CSV log (no car details).
  static SessionSummary scanCsv(String text, {String fileName = '', DateTime? fallbackStart}) {
    final lines = const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty || !lines.first.startsWith('time_s')) throw const FormatException('Not a Revline CSV log');
    double last = 0;
    for (var i = lines.length - 1; i > 0; i--) {
      final v = double.tryParse(lines[i].split(',').first);
      if (v != null) {
        last = v;
        break;
      }
    }
    final cols = _csvCells(lines.first).where((h) => h.trim() != 'time_s' && h.trim() != 'event').length;
    return SessionSummary(
      started: startFromFileName(fileName) ?? fallbackStart ?? DateTime.fromMillisecondsSinceEpoch(0),
      duration: last,
      channelCount: cols,
      car: const SessionCar(),
      demo: false,
      complete: true,
      codeCount: null,
      source: 'csv',
    );
  }
}

/// "Engine speed (rpm)" → channel; matched to the PID table by label where possible.
SessionChannel _csvChannel(String header) {
  final h = header.trim();
  final m = RegExp(r'^(.*)\(([^()]*)\)\s*$').firstMatch(h);
  final label = (m?.group(1) ?? h).trim();
  final unit = (m?.group(2) ?? '').trim();
  if (label.toLowerCase() == 'voltage' && unit == 'V') return SessionChannel.voltage;
  PidDef? p;
  for (final d in pidById.values) {
    if (d.label == label || d.name == label) {
      p = d;
      break;
    }
  }
  if (p == null) return SessionChannel(key: 'csv:$label', name: label, unit: unit);
  return SessionChannel(
    key: SessionChannel.pidKey(p.pid),
    pid: p.pid,
    name: p.name,
    short: p.short,
    unit: unit,
    min: unit == p.unit ? p.min : null,
    max: unit == p.unit ? p.max : null,
    decimals: p.decimals,
  );
}

List<String> _csvCells(String line) {
  final out = <String>[];
  final b = StringBuffer();
  var q = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (q) {
      if (ch == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          b.write('"');
          i++;
        } else {
          q = false;
        }
      } else {
        b.write(ch);
      }
    } else if (ch == '"') {
      q = true;
    } else if (ch == ',') {
      out.add(b.toString());
      b.clear();
    } else {
      b.write(ch);
    }
  }
  out.add(b.toString());
  return out;
}
