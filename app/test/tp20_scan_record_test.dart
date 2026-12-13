import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/drive_library.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/log/scan_recorder.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/debuglog/debug_log_view.dart';
import 'package:revline/ui/features/debuglog/debug_menu_view.dart';
import 'package:revline/ui/features/debuglog/tp20_scan_view.dart';
import 'package:revline/ui/features/terminal/terminal_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'storage_test_fakes.dart';

/// PROD-040.18 (TP2.0 scan & record), PROD-040.19 (Settings → Debugging &
/// logging) and PROD-060.1 (phone bar: Care folded into Vehicle, ← back).

TransportSpec _demo() => TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(ElmSession.rejectedByAdapter.clear);

  group('scan recorder', () {
    late Directory tmp;
    late DebugLog log;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('revline_scanrec');
      log = DebugLog()..start();
      log.setLevel(DebugLevel.basic);
    });
    tearDown(() {
      log.dispose();
      Logger.root.level = Level.INFO;
      tmp.deleteSync(recursive: true);
    });

    test('one run: scan with every adapter line captured, level put back', () async {
      final v = VehicleRepository();
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(_demo());
      final rec = ScanRecorder(vehicle: v, debug: log, dir: () async => tmp.path, now: () => DateTime(2026, 12, 13, 11, 40, 5));
      final r = await rec.run();

      expect(r.path, '${tmp.path}/tp20-scan-20261213-114005.log');
      expect(r.error, isNull);
      expect(r.found, greaterThan(3));
      expect(r.tp20Found, greaterThanOrEqualTo(3), reason: "the demo car's TP2.0 modules 44, 46, 61");
      expect(r.tp20Tried, greaterThanOrEqualTo(r.tp20Found));
      expect(log.level, DebugLevel.basic, reason: 'level restored');
      expect(rec.running, isFalse);

      final text = File(r.path).readAsStringSync();
      expect(text, contains('TP2.0 scan & record: start'));
      expect(text, contains('debug log was Basic'));
      expect(text, contains('diagnostics before the scan:'));
      expect(RegExp(r'  V  elm +TX ').hasMatch(text), isTrue, reason: 'adapter traffic at Verbose');
      expect(text, contains('ATCAF0'), reason: 'the TP2.0 raw-CAN set-up is in the capture');
      expect(text, contains('result 46 '));
      expect(text, contains('found over TP2.0 · TP2.0 0x21'));
      expect(text, contains('TP2.0 scan & record: done'));
      // Same line format as the debug log, so export redaction applies.
      for (final l in text.split('\n').where((l) => l.isNotEmpty && !l.startsWith('  '))) {
        expect(RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}  [EWIDV]  ').hasMatch(l), isTrue, reason: l);
      }
    });

    test('a level already on Verbose stays Verbose', () async {
      log.setLevel(DebugLevel.verbose);
      final v = VehicleRepository();
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(_demo());
      await ScanRecorder(vehicle: v, debug: log, dir: () async => tmp.path).run();
      expect(log.level, DebugLevel.verbose);
    });

    test('refuses without a connected car and writes nothing', () async {
      final rec = ScanRecorder(vehicle: VehicleRepository(), debug: log, dir: () async => tmp.path);
      await expectLater(rec.run(), throwsStateError);
      expect(tmp.listSync(), isEmpty);
      expect(rec.running, isFalse);
    });

    test('result lines say how each module answered', () {
      final r = ModuleResult(vagUdsModules.first)
        ..present = true
        ..partNumber = '8K5907115N';
      expect(ScanRecorder.resultLine(r), '${r.module.address} ${r.module.name}: found over UDS · part 8K5907115N · no faults');
      final absent = ModuleResult(vagUdsModules.first)..note = 'TP2.0 not tried';
      expect(ScanRecorder.resultLine(absent), contains('no answer · TP2.0 not tried'));
    });
  });

  group('app', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    Future<VehicleRepository> pumpApp(WidgetTester tester, {Size size = const Size(400, 860)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final folder = FakeFolder(prefs, chosen: true);
      final care = CareRepository(prefs, imperial: false);
      final v = VehicleRepository();
      final log = FakeLog(path: '${folder.root}/debug/revline-x.log');
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: SettingsRepository(prefs)),
          ChangeNotifierProvider.value(value: care),
          ChangeNotifierProvider.value(value: care.garage),
          ChangeNotifierProvider.value(value: LinkRepository()),
          ChangeNotifierProvider.value(value: v),
          ChangeNotifierProvider.value(value: PackRepository(prefs)),
          ChangeNotifierProvider.value(value: DriveLibrary(prefs)),
          ChangeNotifierProvider<DataFolder>.value(value: folder),
          ChangeNotifierProvider<DebugLog>.value(value: log),
          Provider.value(value: ScanRecorder(vehicle: v, debug: log, dir: () async => '${folder.root}/debug')),
        ],
        child: RevlineApp(folder: folder),
      ));
      await tester.pumpAndSettle();
      return v;
    }

    Finder navItem(String label) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

    int selected(WidgetTester tester) => tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

    testWidgets('phone bar: Live · Codes · Vehicle · More · Back, no Care', (tester) async {
      await pumpApp(tester);
      for (final l in ['Live', 'Codes', 'Vehicle', 'More', 'Back']) {
        expect(navItem(l), findsOneWidget, reason: l);
      }
      expect(navItem('Care'), findsNothing);
      final back = tester.widget<NavigationDestination>(find.byKey(const ValueKey('nav:back')));
      expect(back.enabled, isFalse, reason: 'nothing to go back to yet');
    });

    testWidgets('← goes back through the screens visited, newest first', (tester) async {
      await pumpApp(tester);
      await tester.tap(navItem('Codes'));
      await tester.pumpAndSettle();
      await tester.tap(navItem('Vehicle'));
      await tester.pumpAndSettle();
      await tester.tap(navItem('More'));
      await tester.pumpAndSettle();
      expect(selected(tester), 3);

      await tester.tap(navItem('Back'));
      await tester.pumpAndSettle();
      expect(selected(tester), 2, reason: 'Vehicle');
      await tester.tap(navItem('Back'));
      await tester.pumpAndSettle();
      expect(selected(tester), 1, reason: 'Codes');
      await tester.tap(navItem('Back'));
      await tester.pumpAndSettle();
      expect(selected(tester), 0, reason: 'Live');
      expect(tester.widget<NavigationDestination>(find.byKey(const ValueKey('nav:back'))).enabled, isFalse);
    });

    testWidgets('a screen opened again is not repeated in the history', (tester) async {
      await pumpApp(tester);
      for (final l in ['Codes', 'Vehicle', 'Codes', 'More']) {
        await tester.tap(navItem(l));
        await tester.pumpAndSettle();
      }
      await tester.tap(navItem('Back'));
      await tester.pumpAndSettle();
      expect(selected(tester), 1, reason: 'Codes');
      await tester.tap(navItem('Back'));
      await tester.pumpAndSettle();
      expect(selected(tester), 2, reason: 'Vehicle, not Codes again');
      await tester.tap(navItem('Back'));
      await tester.pumpAndSettle();
      expect(selected(tester), 0, reason: 'Live');
    });

    testWidgets("phone back goes back a screen; with nothing left it asks before leaving", (tester) async {
      await pumpApp(tester);
      await tester.tap(navItem('Codes'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(selected(tester), 0);
      expect(find.byKey(const ValueKey('pressBackToExit')), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Press back again to exit'), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget, reason: 'still in the app');
    });

    testWidgets('Care opens from More → Maintenance, lights Vehicle, and ← returns', (tester) async {
      await pumpApp(tester);
      await tester.tap(navItem('More'));
      await tester.pumpAndSettle();
      expect(find.text('Live data'), findsNothing, reason: 'More drops tiles that duplicate the bar');
      expect(find.text('Read & clear faults'), findsNothing);
      expect(find.text('Terminal'), findsNothing, reason: 'moved to Debugging & logging');
      expect(find.text('Copy diagnostics'), findsNothing, reason: 'moved to Debugging & logging');
      await tester.tap(find.text('Maintenance'));
      await tester.pumpAndSettle();
      expect(selected(tester), 2, reason: 'Care sits under Vehicle on the phone');
      await tester.tap(navItem('Back'));
      await tester.pumpAndSettle();
      expect(selected(tester), 3, reason: 'back to More');
    });

    testWidgets('desktop keeps Care and has no Back item', (tester) async {
      await pumpApp(tester, size: const Size(1280, 900));
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Care'), findsWidgets);
      expect(find.text('Terminal'), findsNothing, reason: 'Terminal moved into Settings → Debugging & logging');
    });

    testWidgets('Debugging & logging holds the moved features', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await pumpApp(tester);
      final ctx = tester.element(find.byType(NavigationBar));
      openDebugMenu(ctx);
      await tester.pumpAndSettle();
      for (final k in ['debugMenu:log', 'debugMenu:diagnostics', 'debugMenu:tp20', 'debugMenu:terminal', 'debugMenu:transcripts', 'debugMenu:autoStop']) {
        await tester.scrollUntilVisible(find.byKey(ValueKey(k)), 200, scrollable: find.byType(Scrollable).first);
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      // Recording setting works from here.
      final settings = Provider.of<SettingsRepository>(ctx, listen: false);
      await tester.ensureVisible(find.byKey(const ValueKey('debugMenu:autoStop')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('debugMenu:autoStop')));
      await tester.pumpAndSettle();
      expect(settings.autoStopRecording, isFalse);

      await tester.ensureVisible(find.byKey(const ValueKey('debugMenu:diagnostics')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('debugMenu:diagnostics')));
      await tester.pump();
      expect(copied, startsWith('Revline diagnostics'));

      await tester.ensureVisible(find.byKey(const ValueKey('debugMenu:terminal')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('debugMenu:terminal')));
      await tester.pumpAndSettle();
      expect(find.byType(TerminalView), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('debugMenu:log')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('debugMenu:log')));
      await tester.pumpAndSettle();
      expect(find.byType(DebugLogView), findsOneWidget);
    });

    testWidgets('TP2.0 scan page: start needs a connected car', (tester) async {
      await pumpApp(tester);
      openTp20Scan(tester.element(find.byType(NavigationBar)));
      await tester.pumpAndSettle();
      expect(find.byType(Tp20ScanView), findsOneWidget);
      expect(find.text('Connect the adapter with the ignition on (engine off) first.'), findsOneWidget);
      final start = tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('tp20scan:start')));
      expect(start.onPressed, isNull);
      expect(find.text('None yet.'), findsOneWidget);
      expect(RevTokens, isNotNull);
    });
  });
}
