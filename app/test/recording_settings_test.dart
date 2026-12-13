import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/models/record_set.dart';
import 'package:revline/data/recording_binding.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

BenchResult bench(String key, DateTime at) => BenchResult(adapterKey: key, at: at, car: 'A5', quick: true, demo: false, steps: const [
      BenchStep(sensors: 1, hz: 14, meanReplyMs: 70, p95CycleMs: 90, timeouts: 0, noData: 0, perPidMs: {}),
    ]);

Future<SettingsRepository> fresh() async => SettingsRepository(await SharedPreferences.getInstance());

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('recording and quality defaults (PROD-040.18 spec)', () async {
    final s = await fresh();
    expect(s.recordDefault, RecordSet.gauges);
    expect(s.savedPids, isEmpty);
    expect(s.slowPerCycle, 3);
    expect(s.voltEverySec, 5);
    expect(s.includeSystemData, isFalse);
    expect(s.csvQualityCols, isTrue);
    expect(s.staleAfterSec, 2);
    expect(s.lowFreshPct, 80);
    expect(s.recoverFreshPct, 90);
    expect(s.lowTimeouts, 3);
    expect(s.greenPct, 90);
    expect(s.qualityPopup, isTrue);
    expect(s.benchResults, isEmpty);
    expect(s.qualityThresholds.lowFresh, .80);
    expect(s.qualityThresholds.recoverFresh, .90);
  });

  test('every recording setting persists', () async {
    final s = await fresh();
    s
      ..setRecordDefault(RecordSet.fast)
      ..setSavedPids([0x0C, 0x10])
      ..setSlowPerCycle(6)
      ..setVoltEverySec(15)
      ..setIncludeSystemData(true)
      ..setCsvQualityCols(false)
      ..setStaleAfterSec(5)
      ..setLowFreshPct(70)
      ..setRecoverFreshPct(95)
      ..setLowTimeouts(5)
      ..setGreenPct(95)
      ..setQualityPopup(false);
    final b = await fresh();
    expect(b.recordDefault, RecordSet.fast);
    expect(b.savedPids, [0x0C, 0x10]);
    expect(b.slowPerCycle, 6);
    expect(b.voltEverySec, 15);
    expect(b.includeSystemData, isTrue);
    expect(b.csvQualityCols, isFalse);
    expect(b.staleAfterSec, 5);
    expect(b.lowFreshPct, 70);
    expect(b.recoverFreshPct, 95);
    expect(b.lowTimeouts, 5);
    expect(b.greenPct, 95);
    expect(b.qualityPopup, isFalse);
  });

  test('a choice outside the list falls back to the default', () async {
    SharedPreferences.setMockInitialValues({'recSlow': 4, 'qStale': 3, 'recVolt': 2});
    final s = await fresh();
    expect(s.slowPerCycle, 3);
    expect(s.staleAfterSec, 2);
    expect(s.voltEverySec, 5);
  });

  test('benchmark results: newest per adapter, capped at 20, deletable', () async {
    final s = await fresh();
    s.saveBench(bench('a', DateTime(2026, 12, 1)));
    s.saveBench(bench('b', DateTime(2026, 12, 2)));
    s.saveBench(bench('a', DateTime(2026, 12, 3)));
    expect(s.latestBench('a')!.at, DateTime(2026, 12, 3));
    expect(s.latestBench('b')!.at, DateTime(2026, 12, 2));
    expect(s.latestBench('c'), isNull);
    for (var i = 0; i < 25; i++) {
      s.saveBench(bench('x', DateTime(2026, 12, 4).add(Duration(minutes: i))));
    }
    expect(s.benchResults.length, 20);
    final b = await fresh();
    expect(b.benchResults.length, 20);
    expect(b.benchResults.first.at, DateTime(2026, 12, 4).add(const Duration(minutes: 24)));
    b.deleteBench(0);
    expect(b.benchResults.first.at, DateTime(2026, 12, 4).add(const Duration(minutes: 23)));
  });

  group('pidsForSet', () {
    test('fast set keeps only supported PIDs, in table order', () {
      final p = pidsForSet(RecordSet.fast, supported: {0x0D, 0x0C}, gaugePids: const [], savedPids: const []);
      expect([for (final x in p) x.pid], [0x0C, 0x0D]);
    });
    test('gauges always include RPM', () {
      final p = pidsForSet(RecordSet.gauges, supported: const {}, gaugePids: const [0x05], savedPids: const []);
      expect([for (final x in p) x.pid], containsAll([0x0C, 0x05]));
    });
    test('saved set uses the saved PIDs', () {
      final p = pidsForSet(RecordSet.saved, supported: const {}, gaugePids: const [], savedPids: const [0x10]);
      expect([for (final x in p) x.pid], [0x10]);
    });
    test('every supported is the supported table PIDs', () {
      final p = pidsForSet(RecordSet.all, supported: {0x0C, 0x05, 0x10}, gaugePids: const [], savedPids: const []);
      expect([for (final x in p) x.pid], [0x05, 0x0C, 0x10]);
    });
    test('labels', () {
      expect([for (final s in RecordSet.values) s.label], ['Gauges on screen', 'Fast set', 'Every supported', 'My saved set']);
    });
  });

  test('recording extras: defaults and persistence', () async {
    final s = await fresh();
    expect(s.stopAfterMin, 0);
    expect(s.startWhenMoving, isFalse);
    expect(s.readAtStart, isFalse);
    expect(s.markers, isFalse);
    expect(SettingsRepository.stopAfterChoices, [0, 1, 5, 15, 60]);
    s
      ..setStopAfterMin(15)
      ..setStartWhenMoving(true)
      ..setReadAtStart(true)
      ..setMarkers(true);
    final b = await fresh();
    expect(b.stopAfterMin, 15);
    expect(b.startWhenMoving, isTrue);
    expect(b.readAtStart, isTrue);
    expect(b.markers, isTrue);
  });

  test('settings reach the vehicle, now and on change', () async {
    final s = await fresh();
    final v = VehicleRepository();
    bindRecording(s, v);
    expect(v.stopAfter, isNull);
    s
      ..setStopAfterMin(15)
      ..setReadAtStart(true)
      ..setStartWhenMoving(true)
      ..setStaleAfterSec(5);
    expect(v.stopAfter, const Duration(minutes: 15));
    expect(v.readAtStart, isTrue);
    expect(v.startWhenMoving, isTrue);
    expect(v.onAutoStart, isNotNull);
    expect(v.staleAfter, const Duration(seconds: 5));
  });
}
