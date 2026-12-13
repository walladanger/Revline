import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/models/record_set.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/units.dart';
import 'package:revline/ui/features/record/record_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// PROD-040.18: one record pill on every preset, with a quick menu of what
/// to record, estimates from the adapter benchmark, and a quick benchmark.

BenchResult bench(String key, {double hz16 = 2.1, bool demo = false}) =>
    BenchResult(adapterKey: key, at: DateTime(2026, 12, 12), car: '', quick: true, demo: demo, steps: [
      const BenchStep(sensors: 1, hz: 14, meanReplyMs: 0, p95CycleMs: 0, timeouts: 0, noData: 0, perPidMs: {}),
      const BenchStep(sensors: 4, hz: 9, meanReplyMs: 0, p95CycleMs: 0, timeouts: 0, noData: 0, perPidMs: {}),
      BenchStep(sensors: 16, hz: hz16, meanReplyMs: 0, p95CycleMs: 0, timeouts: 0, noData: 0, perPidMs: const {}),
    ]);

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rev_pill_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(SettingsRepository, VehicleRepository)> boot(WidgetTester tester, {RevTokens? preset}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs);
    if (preset != null) settings.setPreset(preset);
    final care = CareRepository(prefs);
    final vehicle = VehicleRepository()
      ..drivesDir = (() async => '${tmp.path}/drives')
      ..csvDir = (() async => '${tmp.path}/csv');
    care.garage.attach(vehicle);
    await tester.binding.setSurfaceSize(const Size(412, 900));
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: care),
        ChangeNotifierProvider.value(value: care.garage),
        ChangeNotifierProvider(create: (_) => LinkRepository()),
        ChangeNotifierProvider.value(value: vehicle),
        ChangeNotifierProvider(create: (_) => PackRepository(prefs)),
      ],
      child: const RevlineApp(),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    return (settings, vehicle);
  }

  Future<void> connectDemo(WidgetTester tester, VehicleRepository v) async {
    await tester.runAsync(() async {
      await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      for (var i = 0; i < 300 && !v.isConnected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> done(WidgetTester tester, VehicleRepository v) async {
    if (v.logging) await tester.runAsync(() => v.stopLog());
    await tester.runAsync(() => v.disconnect());
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('rec-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  for (final preset in Presets.all) {
    testWidgets('${preset.id}: the same record pill with a menu', (tester) async {
      final (_, v) = await boot(tester, preset: preset);
      expect(find.byKey(const ValueKey('rec-pill')), findsOneWidget, reason: 'shown, greyed, before connecting');
      await connectDemo(tester, v);
      expect(find.byKey(const ValueKey('rec-pill')), findsOneWidget);
      expect(find.byKey(const ValueKey('rec-menu')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('rec-label'))).data, 'Record');
      expect(find.text('REC'), findsNothing);
      await done(tester, v);
    });
  }

  testWidgets('menu lists the sets; before any benchmark there are no estimates', (tester) async {
    final (_, v) = await boot(tester);
    await connectDemo(tester, v);
    await openMenu(tester);
    expect(find.textContaining('Gauges on screen'), findsOneWidget);
    expect(find.textContaining('Fast set ('), findsOneWidget);
    expect(find.textContaining('Every supported ('), findsOneWidget);
    expect(find.text('Pick sensors…'), findsOneWidget);
    expect(find.text('System data'), findsOneWidget);
    expect(find.text('Quick benchmark'), findsOneWidget);
    expect(find.textContaining('not run yet'), findsOneWidget, reason: 'no benchmark yet: no estimates, Quick benchmark says so');
    expect(find.textContaining('≈'), findsNothing);
    await tester.tapAt(const Offset(5, 880));
    await tester.pump(const Duration(milliseconds: 400));
    await done(tester, v);
  });

  testWidgets('the menu is compact: about half a phone wide, short rows', (tester) async {
    final (s, v) = await boot(tester);
    await connectDemo(tester, v);
    s.saveBench(bench(v.currentAdapterKey, hz16: 1.2));
    await tester.pump();
    await openMenu(tester);
    final menu = tester.getRect(find.ancestor(of: find.textContaining('Fast set ('), matching: find.byType(Material)).first);
    expect(menu.width, lessThanOrEqualTo(230));
    final rows = tester.getRect(find.textContaining('Every supported (')).top - tester.getRect(find.textContaining('Fast set (')).top;
    expect(rows, inInclusiveRange(40, 56), reason: 'two lines a row: name, then detail');
    await tester.tapAt(const Offset(5, 880));
    await tester.pump(const Duration(milliseconds: 400));
    await done(tester, v);
  });

  testWidgets('estimates come from the benchmark; slow sets are marked, not hidden', (tester) async {
    final (s, v) = await boot(tester);
    await connectDemo(tester, v);
    s.saveBench(bench(v.currentAdapterKey, hz16: 1.2));
    await tester.pump();
    await openMenu(tester);
    expect(find.textContaining('≈'), findsWidgets);
    expect(find.textContaining('slow on this adapter'), findsWidgets);
    await tester.tap(find.textContaining('Every supported ('));
    for (var i = 0; i < 100 && !v.logging; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(v.logging, isTrue, reason: 'a slow set can still be recorded');
    await done(tester, v);
  });

  testWidgets('picking Fast set records those PIDs and leaves the default alone', (tester) async {
    final (s, v) = await boot(tester);
    await connectDemo(tester, v);
    await openMenu(tester);
    await tester.tap(find.textContaining('Fast set ('));
    for (var i = 0; i < 100 && !v.logging; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(v.logging, isTrue);
    await tester.runAsync(() => v.stopLog());
    final d = DriveSession.parse(File(v.sessionPath!).readAsStringSync());
    final keys = d.channels.map((c) => c.key).where((k) => k != 'volt').toList();
    final want = pidsForSet(RecordSet.fast, supported: v.supported, gaugePids: const [], savedPids: const []);
    expect(keys, [for (final p in want) SessionChannel.forPid(p).key]);
    expect(s.recordDefault, RecordSet.gauges);
    await done(tester, v);
  });

  testWidgets('the system data choice is remembered', (tester) async {
    final (s, v) = await boot(tester);
    await connectDemo(tester, v);
    await openMenu(tester);
    await tester.tap(find.text('System data'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(s.includeSystemData, isTrue);
    await done(tester, v);
  });

  testWidgets('recording shows the time; low quality turns the pill amber', (tester) async {
    final (_, v) = await boot(tester);
    await connectDemo(tester, v);
    v
      ..staleAfter = const Duration(milliseconds: 1)
      ..slowPerCycle = 1
      ..thresholds = const QualityThresholds(lowFresh: 0.99, recoverFresh: 1.01);
    await tester.runAsync(() async {
      await v.startLog([pidById[0x0C]!, pidById[0x05]!, pidById[0x0F]!, pidById[0x46]!], const Units(UnitSystem.metric));
      for (var i = 0; i < 200 && !v.qualityLow; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(v.qualityLow, isTrue);
    expect(tester.widget<Text>(find.byKey(const ValueKey('rec-label'))).data, matches(RegExp(r'^Stop · 0:0\d · low$')));
    await done(tester, v);
  });

  group('estimateLabel', () {
    test('words', () {
      const two = Duration(seconds: 2);
      expect(estimateLabel(bench: null, fast: 4, slow: 0, slowPerCycle: 3, staleAfter: two), 'run a benchmark');
      expect(estimateLabel(bench: bench('k'), fast: 4, slow: 0, slowPerCycle: 3, staleAfter: two), '≈ 9 Hz');
      expect(estimateLabel(bench: bench('k'), fast: 16, slow: 30, slowPerCycle: 3, staleAfter: two), 'slow on this adapter');
      expect(estimateLabel(bench: bench('k', demo: true), fast: 4, slow: 0, slowPerCycle: 3, staleAfter: two), '≈ 9 Hz · demo');
    });
    test('system data file growth per hour', () {
      expect(systemMbPerHour(hz: 10, sensors: 10), 29);
      expect(systemMbPerHour(hz: 10, sensors: perCycle(fast: 4, slow: 30, slowPerCycle: 3)), 20);
    });
  });

  testWidgets('menu rows explain themselves on a second line', (tester) async {
    final (s, v) = await boot(tester);
    await connectDemo(tester, v);
    s.saveBench(bench(v.currentAdapterKey));
    await tester.pump();
    await openMenu(tester);
    expect(find.textContaining('every cycle'), findsOneWidget);
    expect(find.textContaining('adapter traffic'), findsOneWidget);
    expect(find.text('Stop after'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    await tester.tapAt(const Offset(5, 880));
    await tester.pump(const Duration(milliseconds: 400));
    await done(tester, v);
  });

  testWidgets('Stop after is picked from the menu and kept', (tester) async {
    final (s, v) = await boot(tester);
    await connectDemo(tester, v);
    await openMenu(tester);
    await tester.tap(find.text('Stop after'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('15 min'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(s.stopAfterMin, 15);
    await done(tester, v);
  });

  testWidgets('the marker flag shows only while recording with markers on', (tester) async {
    final (s, v) = await boot(tester);
    await connectDemo(tester, v);
    expect(find.byKey(const ValueKey('rec-marker')), findsNothing);
    await tester.runAsync(() => v.startLog([pidById[0x0C]!], const Units(UnitSystem.metric)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('rec-marker')), findsNothing, reason: 'markers off');
    s.setMarkers(true);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('rec-marker')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(v.markerCount, 1);
    await done(tester, v);
    expect(find.byKey(const ValueKey('rec-marker')), findsNothing);
  });
}
