import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('fuel rate', () {
    test('uses PID 5E directly when present', () {
      expect(TripComputer.fuelRateLph({0x5E: 3.2, 0x10: 50}), 3.2);
    });

    test('derives from MAF for petrol: 10 g/s ≈ 3.29 L/h', () {
      // 10 g/s * 3600 / 14.7 / 745 g/L = 3.287 L/h
      expect(TripComputer.fuelRateLph({0x10: 10}), closeTo(3.287, 0.01));
    });

    test('diesel and ethanol change stoichiometry and density', () {
      final petrol = TripComputer.fuelRateLph({0x10: 10})!;
      final diesel = TripComputer.fuelRateLph({0x10: 10, 0x51: 4})!;
      final e85 = TripComputer.fuelRateLph({0x10: 10, 0x52: 85})!;
      expect(diesel, lessThan(petrol)); // denser fuel, similar AFR → fewer litres
      expect(e85, greaterThan(petrol * 1.3)); // ethanol needs much more fuel
    });

    test('rich commanded lambda increases fuel', () {
      expect(TripComputer.fuelRateLph({0x10: 10, 0x44: 0.85})!, greaterThan(TripComputer.fuelRateLph({0x10: 10})!));
    });
  });

  group('trip computer', () {
    test('integrates distance, fuel, economy and idle time', () {
      final trip = TripComputer();
      final t0 = DateTime(2026, 11, 19, 12);
      // 60 s idling, then 360 s at a steady 60 km/h with 6 L/h.
      for (var s = 0; s <= 60; s++) {
        trip.update({0x0D: 0, 0x5E: 0.8}, t0.add(Duration(seconds: s)));
      }
      Map<int, double> last = {};
      for (var s = 61; s <= 420; s++) {
        last = trip.update({0x0D: 60, 0x5E: 6}, t0.add(Duration(seconds: s)));
      }
      expect(trip.distanceKm, closeTo(6.0, 0.05)); // 60 km/h * 0.1 h (+ half-step ramp)
      expect(trip.fuelL, closeTo(0.8 / 60 + 6 * 0.1, 0.02));
      expect(trip.idling, const Duration(seconds: 60)); // the 60→61 s step is classed as driving
      expect(last[CPid.economy], closeTo(10.0, 0.01)); // 6 L/h at 60 km/h
      expect(last[CPid.tripEconomy]!, closeTo(trip.fuelL / trip.distanceKm * 100, 1e-9));
      expect(trip.maxKmh, 60);
    });

    test('ignores long gaps such as link drops', () {
      final trip = TripComputer();
      final t0 = DateTime(2026);
      trip.update({0x0D: 100}, t0);
      trip.update({0x0D: 100}, t0.add(const Duration(seconds: 30)));
      expect(trip.distanceKm, 0);
    });

    test('boost and AFR', () {
      final out = TripComputer().update({0x0B: 180, 0x33: 100, 0x44: 0.9}, DateTime(2026));
      expect(out[CPid.boost], 80);
      expect(out[CPid.afr], closeTo(13.23, 0.001));
    });

    test('computed availability follows supported inputs', () {
      final ids = availableComputed({0x0D, 0x10, 0x0B}).map((p) => p.pid).toSet();
      expect(ids, containsAll([CPid.fuelRate, CPid.economy, CPid.boost, CPid.tripDistance]));
      expect(ids.contains(CPid.afr), isFalse);
      expect(inputsFor([CPid.economy], {0x0D, 0x10}), containsAll([0x10, 0x0D]));
      expect(isComputedPid(CPid.boost), isTrue);
      expect(pidById[CPid.boost]!.unit, 'kPa');
    });
  });

  group('0-60 timer', () {
    test('arms at standstill, interpolates start and finish', () {
      final a = AccelTimer();
      final t0 = DateTime(2026);
      a.update(0, t0);
      expect(a.state, AccelState.armed);
      // Linear launch: +10 km/h every 0.5 s → 96.56 km/h at 4.828 s after 0.
      for (var i = 1; i <= 12; i++) {
        a.update(i * 10.0, t0.add(Duration(milliseconds: 500 * i)));
      }
      expect(a.state, AccelState.done);
      // start interpolated at 0.5 km/h (0.025 s), finish at 96.56 km/h (4.828 s)
      expect(a.last!.inMilliseconds, closeTo(4803, 3));
      expect(a.best, a.last);
    });

    test('stopping mid-run aborts and re-arms', () {
      final a = AccelTimer();
      final t0 = DateTime(2026);
      a
        ..update(0, t0)
        ..update(20, t0.add(const Duration(seconds: 1)))
        ..update(0, t0.add(const Duration(seconds: 2)));
      expect(a.state, AccelState.armed);
      expect(a.last, isNull);
    });
  });

  group('alarms', () {
    test('delayed alarms require a continuous threshold crossing', () {
      final m = AlarmMonitor();
      const rules = [AlarmRule(pid: 0x05, above: 110, delayMs: 2000)];
      final t = DateTime(2026);
      expect(m.check(rules, {0x05: 111}, t), isEmpty);
      expect(m.check(rules, {0x05: 112}, t.add(const Duration(seconds: 1))), isEmpty);
      expect(m.check(rules, {0x05: 109}, t.add(const Duration(milliseconds: 1500))), isEmpty);
      expect(m.check(rules, {0x05: 112}, t.add(const Duration(seconds: 2))), isEmpty);
      expect(m.check(rules, {0x05: 113}, t.add(const Duration(seconds: 4))), hasLength(1));
      expect(m.check(rules, {0x05: 112}, t.add(const Duration(seconds: 5))), isEmpty);
      expect(m.active, hasLength(1));
    });

    test('missing readings reset pending alarms and delay survives serialization', () {
      final m = AlarmMonitor();
      const rule = AlarmRule(pid: 0x42, below: 11.8, delayMs: 3000);
      final t = DateTime(2026);
      m.check([rule], {0x42: 11}, t);
      m.check([rule], {}, t.add(const Duration(seconds: 2)));
      expect(m.check([rule], {0x42: 11}, t.add(const Duration(seconds: 3))), isEmpty);
      expect(m.check([rule], {0x42: 11}, t.add(const Duration(seconds: 6))), hasLength(1));
      expect(AlarmRule.fromJson(rule.toJson()).delayMs, 3000);
      expect(AlarmRule.fromJson({'pid': 0x42, 'below': 11.8}).delayMs, 0);
    });
    test('fires once, holds with hysteresis, clears below band', () {
      final m = AlarmMonitor();
      const rules = [AlarmRule(pid: 0x05, above: 110)];
      final t = DateTime(2026);
      expect(m.check(rules, {0x05: 109}, t), isEmpty);
      expect(m.check(rules, {0x05: 111}, t), hasLength(1));
      expect(m.check(rules, {0x05: 112}, t), isEmpty, reason: 'already active: no new trigger');
      expect(m.check(rules, {0x05: 108.5}, t), isEmpty);
      expect(m.active, isNotEmpty, reason: 'within 2 % hysteresis band → still active');
      m.check(rules, {0x05: 107}, t);
      expect(m.active, isEmpty);
    });

    test('below-limit rule and disabled rules', () {
      final m = AlarmMonitor();
      final fresh = m.check(const [AlarmRule(pid: 0x42, below: 11.8), AlarmRule(pid: 0x0C, above: 6500, enabled: false)],
          {0x42: 11.2, 0x0C: 7000}, DateTime(2026));
      expect(fresh.single.rule.pid, 0x42);
      expect(fresh.single.high, isFalse);
    });

    test('json round trip', () {
      const r = AlarmRule(pid: 0x05, above: 110);
      expect(AlarmRule.fromJson(r.toJson()).key, r.key);
    });
  });

  test('adapter self-test grades the demo adapter', () async {
    final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 2)));
    await client.connect();
    final report = await runAdapterSelfTest(client.session, supported: client.supportedPids, samples: 5);
    expect(report.chip, 'ELM327 (genuine-like)');
    expect(report.grade, 'A');
    expect(report.checks.firstWhere((c) => c.name.startsWith('Multi-PID')).result, CheckResult.pass);
    expect(report.checks.firstWhere((c) => c.name.startsWith('Multi-frame')).result, CheckResult.pass);
    await client.disconnect();
  });
}
