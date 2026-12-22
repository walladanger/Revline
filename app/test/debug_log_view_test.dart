import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/export/exporter.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/log/debug_settings.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/debuglog/debug_export_sheet.dart';
import 'package:revline/ui/features/debuglog/debug_menu_view.dart';
import 'package:revline/ui/features/logging/logging_view.dart';
import 'package:revline/ui/features/settings/settings_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'storage_test_fakes.dart';

const _dir = '/home/u/Documents/Revline/debug';

LogFileInfo _file(String run, {int part = 1, bool clean = true, bool current = false, int bytes = 4096}) {
  final name = part == 1 ? 'revline-$run.log' : 'revline-$run-$part.log';
  return LogFileInfo(
    path: '$_dir/$name',
    name: name,
    bytes: bytes,
    modified: DateTime(2026, 11, 30, 10),
    closedCleanly: clean,
    current: current,
    run: run,
  );
}

LogLine _line(Level level, String area, String msg) {
  final letter = RevLog.letter(level);
  return LogLine(
    time: DateTime(2026, 11, 30, 10, 15),
    level: level,
    area: area,
    text: '2026-11-30 10:15:00.000  $letter  ${area.padRight(8)} $msg',
  );
}

void main() {
  late SharedPreferences prefs;
  late SettingsRepository settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsRepository(prefs);
  });
  tearDown(() => Logger.root.level = Level.INFO);

  final files = [
    _file('20261130-101500', current: true),
    _file('20261129-200000', clean: false), // the previous run, crashed
    _file('20261128-090000', part: 2),
    _file('20261128-090000'),
  ];

  Future<(FakeLog, FakeExporter)> pump(WidgetTester tester, {FakeLog? log, Widget? home}) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final l = log ?? FakeLog(fileList: [...files], path: files.first.path);
    final folder = FakeFolder(prefs, chosen: true);
    final exporter = FakeExporter(folder, l, prefs);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: PackRepository(prefs)),
        ChangeNotifierProvider.value(value: CareRepository(prefs, imperial: false)),
        ChangeNotifierProvider.value(value: VehicleRepository()),
        ChangeNotifierProvider<DataFolder>.value(value: folder),
        ChangeNotifierProvider<DebugLog>.value(value: l),
        Provider<Exporter>.value(value: exporter),
      ],
      child: MaterialApp(theme: Presets.byId('garage').toTheme(), home: home ?? const LoggingView(initialTab: 3)),
    ));
    await tester.pumpAndSettle();
    return (l, exporter);
  }

  testWidgets('Settings → Data opens Storage and Debugging & logging, which opens the Debug log', (tester) async {
    await pump(tester, home: const Scaffold(body: SettingsView()));
    final menu = find.byKey(const ValueKey('settings:debugMenu'));
    await tester.scrollUntilVisible(menu, 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('/home/u/Documents/Revline'), findsOneWidget);
    expect(find.text('Debug log (Basic), diagnostics, TP2.0 scan, terminal, recording'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings:debugLog')), findsNothing, reason: 'moved, not duplicated');
    await tester.ensureVisible(menu);
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(find.byType(DebugMenuView), findsOneWidget);
    expect(find.text('Basic · view, export or clear'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('debugMenu:log')));
    await tester.pumpAndSettle();
    expect(find.byType(LoggingView), findsOneWidget);
    expect(find.text('Data logging & diagnostics'), findsOneWidget);
  });

  testWidgets('changing the level updates settings, prefs and the logger', (tester) async {
    final (log, _) = await pump(tester);
    bindDebugSettings(settings, log);
    expect(Logger.root.level, Level.INFO);
    await tester.tap(find.byKey(const ValueKey('debug:level:verbose')));
    await tester.pump();
    expect(settings.debugLevel, DebugLevel.verbose);
    expect(prefs.getString('debugLevel'), 'verbose');
    expect(Logger.root.level, Level.ALL);
    expect(log.level, DebugLevel.verbose);

    await tester.tap(find.text('250 MB'));
    await tester.pump();
    expect(settings.debugCapMb, 250);
    // Survive a restart.
    final again = SettingsRepository(prefs);
    expect(again.debugLevel, DebugLevel.verbose);
    expect(again.debugCapMb, 250);
  });

  testWidgets('the ended-early notice and badges show', (tester) async {
    final log = _EndedEarlyLog(fileList: [...files], path: files.first.path);
    await pump(tester, log: log);
    expect(find.byKey(const ValueKey('debug:endedEarly')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('debug:tab:files')));
    await tester.pumpAndSettle();
    expect(find.text('current'), findsOneWidget);
    expect(find.text('ended early'), findsOneWidget);
    expect(find.textContaining(RegExp('files · 4 · 16 kb', caseSensitive: false)), findsOneWidget);
  });

  testWidgets('Clear asks first and keeps the current file', (tester) async {
    final (log, _) = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('debug:tab:files')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('debug:clear')));
    await tester.pumpAndSettle();
    expect(find.text('Clear old logs?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(log.clears, 0);
    await tester.tap(find.byKey(const ValueKey('debug:clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('debug:clear:confirm')));
    await tester.pumpAndSettle();
    expect(log.clears, 1);
    expect(find.text('revline-20261130-101500.log'), findsOneWidget);
    expect(find.text('revline-20261129-200000.log'), findsNothing);
  });

  testWidgets('the live view filters by level and area and searches', (tester) async {
    final log = FakeLog(lines: [
      _line(Level.INFO, 'connect', 'connect: Demo car'),
      _line(Level.FINE, 'connect', 'Initialising adapter… (+12 ms)'),
      _line(Level.WARNING, 'connect', 'link lost'),
      _line(Level.SEVERE, 'app', 'uncaught error'),
      _line(Level.FINEST, 'elm', 'TX 010C'),
    ]);
    await pump(tester, log: log);
    await tester.tap(find.byKey(const ValueKey('debug:tab:live')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('5 of 5'), findsOneWidget);

    // Hide D and V.
    await tester.tap(find.byKey(const ValueKey('live:level:D')));
    await tester.tap(find.byKey(const ValueKey('live:level:V')));
    await tester.pump();
    expect(find.text('3 of 5'), findsOneWidget);
    expect(find.textContaining('TX 010C'), findsNothing);

    // Area: connect only.
    await tester.tap(find.byKey(const ValueKey('live:area')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('connect').last);
    await tester.pumpAndSettle();
    expect(find.text('2 of 5'), findsOneWidget);
    expect(find.textContaining('uncaught error'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('live:search')), 'LOST');
    await tester.pump();
    expect(find.text('1 of 5'), findsOneWidget);
    expect(find.textContaining('link lost'), findsOneWidget);
  });

  group('export', () {
    testWidgets('starts with the current and previous runs; ticks decide what is hidden', (tester) async {
      final (_, exporter) = await pump(tester);
      await tester.tap(find.byKey(const ValueKey('debug:export')));
      await tester.pumpAndSettle();
      expect(find.text('Export debug logs'), findsOneWidget);
      CheckboxListTile tile(String name) =>
          tester.widget<CheckboxListTile>(find.byKey(ValueKey('export:file:$name')));
      expect(tile('revline-20261130-101500.log').value, isTrue);
      expect(tile('revline-20261129-200000.log').value, isTrue);
      expect(tile('revline-20261128-090000.log').value, isFalse);

      // Keep VIN and paths hidden, show adapter IDs and network.
      await tapIn(tester, const ValueKey('export:kind:adapterId'));
      await tapIn(tester, const ValueKey('export:kind:network'));
      await tapIn(tester, const ValueKey('export:go'));
      await tester.pumpAndSettle();
      expect(exporter.debugRedact, {RedactKind.vin, RedactKind.paths});
      expect(exporter.debugPaths, ['$_dir/revline-20261129-200000.log', '$_dir/revline-20261130-101500.log']);
      // Remembered for next time.
      expect(settings.redactKinds, {RedactKind.vin, RedactKind.paths});
      expect(prefs.getStringList('redactKinds'), ['vin', 'paths']);
    });

    testWidgets('switching Hide personal details off exports as written', (tester) async {
      final (_, exporter) = await pump(tester);
      await tester.tap(find.byKey(const ValueKey('debug:export')));
      await tester.pumpAndSettle();
      await tapIn(tester, const ValueKey('export:hide'));
      expect(tester.widget<CheckboxListTile>(find.byKey(const ValueKey('export:kind:vin'))).onChanged, isNull);
      await tapIn(tester, const ValueKey('export:go'));
      await tester.pumpAndSettle();
      expect(exporter.debugRedact, isEmpty);
      expect(settings.redactExports, isFalse);
      expect(SettingsRepository(prefs).redactExports, isFalse);
      expect(SettingsRepository(prefs).redactKinds, RedactKind.values.toSet()); // ticks kept for next time
    });

    test('default runs: current plus the one before; all parts of each', () {
      final picked = DebugExportSheet.defaultPaths([
        _file('20261130-101500', part: 2, current: true),
        _file('20261130-101500'),
        _file('20261129-200000'),
        _file('20261128-090000'),
      ]);
      expect(picked, {
        '$_dir/revline-20261130-101500-2.log',
        '$_dir/revline-20261130-101500.log',
        '$_dir/revline-20261129-200000.log',
      });
    });
  });
}

/// Scrolls [key] into view inside the sheet, then taps it.
Future<void> tapIn(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pump();
}

class _EndedEarlyLog extends FakeLog {
  _EndedEarlyLog({super.fileList, super.path});
  @override
  bool? get previousRunClean => false;
}
