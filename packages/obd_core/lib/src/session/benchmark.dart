/// Adapter benchmark (PROD-040.18): how fast this adapter really reads
/// sensors, so the record options can say what it will keep up with.
///
/// Read-only: it only sends the Mode 01 requests live data already uses.
library;

import 'dart:math' as math;

import '../elm/elm_response.dart';
import '../obd_client.dart';
import '../pids/pid_table.dart';

const quickCounts = [1, 4, 16];
const quickStep = Duration(seconds: 5);

/// One step: [sensors] PIDs read over and over for a fixed time.
class BenchStep {
  const BenchStep({
    required this.sensors,
    required this.hz,
    required this.meanReplyMs,
    required this.p95CycleMs,
    required this.timeouts,
    required this.noData,
    required this.perPidMs,
  });

  final int sensors;

  /// Full cycles (every sensor once) per second.
  final double hz;

  /// Average time per sensor in a cycle.
  final double meanReplyMs;
  final double p95CycleMs;
  final int timeouts;
  final int noData;

  /// Reply time of each PID read on its own (full benchmark only).
  final Map<int, double> perPidMs;

  Map<String, Object?> toJson() => {
        'sensors': sensors,
        'hz': hz,
        'meanReplyMs': meanReplyMs,
        'p95CycleMs': p95CycleMs,
        'timeouts': timeouts,
        'noData': noData,
        'perPidMs': {for (final e in perPidMs.entries) '${e.key}': e.value},
      };

  factory BenchStep.fromJson(Map<String, dynamic> j) => BenchStep(
        sensors: (j['sensors'] as num).toInt(),
        hz: (j['hz'] as num).toDouble(),
        meanReplyMs: (j['meanReplyMs'] as num?)?.toDouble() ?? 0,
        p95CycleMs: (j['p95CycleMs'] as num?)?.toDouble() ?? 0,
        timeouts: (j['timeouts'] as num?)?.toInt() ?? 0,
        noData: (j['noData'] as num?)?.toInt() ?? 0,
        perPidMs: {
          for (final e in ((j['perPidMs'] as Map?) ?? const {}).entries)
            if (int.tryParse('${e.key}') != null) int.parse('${e.key}'): (e.value as num).toDouble(),
        },
      );
}

class BenchResult {
  const BenchResult({
    required this.adapterKey,
    required this.at,
    required this.car,
    required this.quick,
    required this.demo,
    required this.steps,
  });

  final String adapterKey;
  final DateTime at;

  /// The car's name as shown in the app (never the VIN).
  final String car;
  final bool quick;
  final bool demo;
  final List<BenchStep> steps;

  Map<String, Object?> toJson() => {
        'adapterKey': adapterKey,
        'at': at.toIso8601String(),
        'car': car,
        'quick': quick,
        'demo': demo,
        'steps': [for (final s in steps) s.toJson()],
      };

  factory BenchResult.fromJson(Map<String, dynamic> j) => BenchResult(
        adapterKey: j['adapterKey'] as String? ?? '',
        at: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
        car: j['car'] as String? ?? '',
        quick: j['quick'] as bool? ?? false,
        demo: j['demo'] as bool? ?? false,
        steps: [for (final s in (j['steps'] as List? ?? const [])) BenchStep.fromJson(s as Map<String, dynamic>)],
      );

  /// "1: 14 Hz · 4: 9 Hz · 16: 2.1 Hz · 0 timeouts"
  String get line {
    String hz(double v) => v >= 10 ? v.toStringAsFixed(0) : v.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
    final outs = steps.fold<int>(0, (a, s) => a + s.timeouts);
    return [for (final s in steps) '${s.sensors}: ${hz(s.hz)} Hz', '$outs timeout${outs == 1 ? '' : 's'}'].join(' · ');
  }
}

/// Results are kept per adapter, not per car: the adapter sets the pace.
String adapterKey({required String name, required String kind, required String version}) => '$kind|$name|$version';

/// Expected cycle rate for [sensors] PIDs: log-linear between measured
/// neighbours, clamped to the nearest end outside the measured range.
double? estimateHz(List<BenchStep> steps, int sensors) {
  if (steps.isEmpty) return null;
  final s = [...steps]..sort((a, b) => a.sensors.compareTo(b.sensors));
  if (sensors <= s.first.sensors) return s.first.hz;
  if (sensors >= s.last.sensors) return s.last.hz;
  for (var i = 0; i < s.length - 1; i++) {
    final a = s[i], b = s[i + 1];
    if (sensors == a.sensors) return a.hz;
    if (sensors > a.sensors && sensors < b.sensors) {
      if (a.hz <= 0 || b.hz <= 0) return math.min(a.hz, b.hz);
      final f = (math.log(sensors) - math.log(a.sensors)) / (math.log(b.sensors) - math.log(a.sensors));
      return math.exp(math.log(a.hz) + f * (math.log(b.hz) - math.log(a.hz)));
    }
  }
  return s.last.hz;
}

/// How old a round-robin (slow) sensor gets between reads.
double estimateStaleSeconds({required int slowCount, required int slowPerCycle, required double hz}) {
  if (slowCount <= 0) return 0;
  if (slowPerCycle <= 0 || hz <= 0) return double.infinity;
  return slowCount / (slowPerCycle * hz);
}

/// Too slow to trust: under 2 Hz, or slow sensors older than stale-after.
bool isSlow({double? hz, double staleSeconds = 0, required Duration staleAfter}) {
  if (hz == null) return false;
  return hz < 2 || staleSeconds > staleAfter.inMilliseconds / 1000;
}

/// Read the first N of [supportedFast] over and over for [perStep], for each
/// N in [counts] (capped at what's supported; repeated counts run once).
/// Returns null as soon as [cancelled] says so.
Future<BenchResult?> runBenchmark({
  required Future<Map<int, PidReading>> Function(List<PidDef>) read,
  required List<PidDef> supportedFast,
  required List<int> counts,
  required Duration perStep,
  required String adapterKey,
  required String car,
  required bool quick,
  bool demo = false,
  bool Function()? cancelled,
  DateTime Function() now = DateTime.now,
}) async {
  bool stop() => cancelled?.call() ?? false;
  final sizes = <int>[];
  for (final c in counts) {
    final n = math.min(c, supportedFast.length);
    if (n > 0 && !sizes.contains(n)) sizes.add(n);
  }
  final steps = <BenchStep>[];
  for (final n in sizes) {
    final pids = supportedFast.sublist(0, n);
    final cycles = <double>[];
    var timeouts = 0, noData = 0;
    final start = now();
    var last = start;
    while (true) {
      if (stop()) return null;
      try {
        final r = await read(pids);
        noData += pids.where((p) => !r.containsKey(p.pid)).length;
      } on ElmException catch (e) {
        if (e.kind == ElmErrorKind.timeout) {
          timeouts++;
        } else if (e.isBenign) {
          noData += n;
        } else {
          rethrow;
        }
      }
      final t = now();
      cycles.add(t.difference(last).inMicroseconds / 1000);
      last = t;
      if (t.difference(start) >= perStep) break;
    }
    final secs = last.difference(start).inMicroseconds / 1e6;
    final sorted = [...cycles]..sort();
    final mean = cycles.isEmpty ? 0.0 : cycles.reduce((a, b) => a + b) / cycles.length;
    final perPid = <int, double>{};
    if (!quick && n == sizes.last) {
      // One pass with each PID on its own, for the per-sensor table.
      for (final p in pids) {
        if (stop()) return null;
        final a = now();
        try {
          await read([p]);
        } on ElmException catch (e) {
          if (e.kind != ElmErrorKind.timeout && !e.isBenign) rethrow;
        }
        perPid[p.pid] = now().difference(a).inMicroseconds / 1000;
      }
    }
    steps.add(BenchStep(
      sensors: n,
      hz: secs <= 0 ? 0 : cycles.length / secs,
      meanReplyMs: mean / n,
      p95CycleMs: sorted.isEmpty ? 0 : sorted[math.min(sorted.length - 1, (sorted.length * 0.95).floor())],
      timeouts: timeouts,
      noData: noData,
      perPidMs: perPid,
    ));
  }
  return BenchResult(adapterKey: adapterKey, at: now(), car: car, quick: quick, demo: demo, steps: steps);
}
