import 'dart:math' as math;

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

BenchStep step(int n, double hz) =>
    BenchStep(sensors: n, hz: hz, meanReplyMs: 0, p95CycleMs: 0, timeouts: 0, noData: 0, perPidMs: const {});

/// A clock that moves [ms] every time it's read.
DateTime Function() ticking(int ms) {
  var t = DateTime(2026, 12, 12, 9);
  return () => t = t.add(Duration(milliseconds: ms));
}

void main() {
  final steps = [step(1, 14), step(4, 9), step(16, 2.1)];

  group('estimates', () {
    test('estimateHz interpolates log-linearly and clamps', () {
      expect(estimateHz(steps, 4), 9);
      expect(estimateHz(steps, 8), closeTo(9 * math.pow(2.1 / 9, 0.5), 0.01));
      expect(estimateHz(steps, 32), 2.1);
      expect(estimateHz(steps, 1), 14);
      expect(estimateHz(const [], 4), isNull);
    });
    test('estimateStaleSeconds', () {
      expect(estimateStaleSeconds(slowCount: 30, slowPerCycle: 3, hz: 5), 2.0);
      expect(estimateStaleSeconds(slowCount: 0, slowPerCycle: 3, hz: 5), 0);
    });
    test('isSlow', () {
      const two = Duration(seconds: 2);
      expect(isSlow(hz: 1.5, staleAfter: two), isTrue);
      expect(isSlow(hz: 5, staleSeconds: 2.5, staleAfter: two), isTrue);
      expect(isSlow(hz: 5, staleSeconds: 1, staleAfter: two), isFalse);
      expect(isSlow(staleAfter: two), isFalse);
    });
    test('adapterKey has no VIN, just the adapter', () {
      expect(adapterKey(name: 'IOS-Vlink', kind: 'ble', version: 'ELM327 v2.2'), 'ble|IOS-Vlink|ELM327 v2.2');
    });
  });

  group('runBenchmark', () {
    final fast = [for (final id in [0x0C, 0x0D, 0x11, 0x04, 0x0B, 0x10, 0x0E, 0x05, 0x06]) pidById[id]!];
    Future<Map<int, PidReading>> all(List<PidDef> ps) async =>
        {for (final p in ps) p.pid: PidReading(p, 1, DateTime(2026))};

    test('caps steps at the supported count', () async {
      final r = await runBenchmark(
        read: all,
        supportedFast: fast,
        counts: quickCounts,
        perStep: quickStep,
        adapterKey: 'k',
        car: 'Audi',
        quick: true,
        now: ticking(100),
      );
      expect([for (final s in r!.steps) s.sensors], [1, 4, 9]);
      expect(r.steps.first.hz, greaterThan(0));
      expect(r.quick, isTrue);
    });

    test('counts no data and timeouts', () async {
      var calls = 0;
      Future<Map<int, PidReading>> flaky(List<PidDef> ps) async {
        calls++;
        if (calls % 5 == 0) throw ElmException(ElmErrorKind.timeout, '010C');
        return {for (final p in ps) if (p.pid != 0x10) p.pid: PidReading(p, 1, DateTime(2026))};
      }

      final r = await runBenchmark(
        read: flaky,
        supportedFast: fast,
        counts: const [9],
        perStep: quickStep,
        adapterKey: 'k',
        car: '',
        quick: false,
        now: ticking(100),
      );
      expect(r!.steps.single.noData, greaterThan(0));
      expect(r.steps.single.timeouts, greaterThan(0));
      expect(r.steps.single.perPidMs.keys, contains(0x0C));
    });

    test('returns null when cancelled', () async {
      var n = 0;
      final r = await runBenchmark(
        read: all,
        supportedFast: fast,
        counts: quickCounts,
        perStep: quickStep,
        adapterKey: 'k',
        car: '',
        quick: true,
        cancelled: () => ++n > 3,
        now: ticking(100),
      );
      expect(r, isNull);
    });

    test('BenchResult json round trip', () {
      final r = BenchResult(adapterKey: 'k', at: DateTime(2026, 12, 12), car: 'A5', quick: true, demo: false, steps: [
        BenchStep(sensors: 4, hz: 9, meanReplyMs: 27.5, p95CycleMs: 120, timeouts: 1, noData: 2, perPidMs: const {12: 30.0}),
      ]);
      final back = BenchResult.fromJson(r.toJson());
      expect(back.adapterKey, 'k');
      expect(back.steps.single.perPidMs[12], 30.0);
      expect(back.steps.single.p95CycleMs, 120);
      expect(back.at, DateTime(2026, 12, 12));
    });
  });
}
