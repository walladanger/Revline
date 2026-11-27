import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/drive_library.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/units.dart';
import 'package:revline/ui/features/drives/drive_chart.dart';
import 'package:revline/ui/features/drives/drive_viewer.dart';
import 'package:revline/ui/features/drives/drives_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'drive_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp, docs, outside;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('revline_drives');
    docs = Directory('${tmp.path}/docs')..createSync();
    outside = Directory('${tmp.path}/downloads')..createSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => docs.path,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<DriveLibrary> library() async {
    SharedPreferences.setMockInitialValues({});
    return DriveLibrary(await SharedPreferences.getInstance());
  }

  group('library', () {
    test('lists drives grouped by car, newest first; old CSVs and unreadable files on their own', () async {
      final lib = await library();
      final dir = Directory(await lib.dir())..createSync(recursive: true);
      writeFixture(dir, 'revline_20261127_081004.revline', syntheticDrive(minutes: 2));
      writeFixture(dir, 'revline_20261126_174200.revline', syntheticDrive(minutes: 1, started: DateTime(2026, 11, 26, 17, 42), seed: 2));
      writeFixture(dir, 'revline_20261120_120000.revline', syntheticDrive(minutes: 1, started: DateTime(2026, 11, 20, 12), demo: true, vin: ''));
      writeFixture(dir, 'revline_20261101_090000.csv', oldCsv);
      writeFixture(dir, 'broken.revline', 'not json');
      writeFixture(dir, 'notes.txt', 'ignored');
      await lib.refresh();

      expect(lib.entries, hasLength(5));
      final g = lib.groups;
      expect(g.map((x) => x.key), [fixtureVin, 'csv', 'demo', 'unreadable']);
      expect(g.first.label, startsWith('Volkswagen'));
      expect(g.first.entries.map((e) => e.summary.started.day), [27, 26]);
      expect(g.first.entries.first.summary.codeCount, 2);
      expect(g.first.entries.first.summary.duration, closeTo(120, 0.01));
      expect(g[1].entries.single.summary.duration, 4.1);
      expect(g.last.entries.single.summary.error, isNotNull);
    });

    test('import copies into the folder, skips duplicates, refuses other files', () async {
      final lib = await library();
      final a = writeFixture(outside, 'revline_20261127_081004.revline', syntheticDrive(minutes: 1));
      final same = writeFixture(Directory('${outside.path}/again')..createSync(), 'revline_20261127_081004.revline', syntheticDrive(minutes: 1));
      final clash = writeFixture(Directory('${outside.path}/other')..createSync(), 'revline_20261127_081004.revline', syntheticDrive(minutes: 1, seed: 9));
      final junk = writeFixture(outside, 'photo.jpg', 'x');
      final fake = writeFixture(outside, 'fake.revline', '{"hello":1}');

      final (ok, problems) = await lib.importFiles([a, same, clash, junk, fake]);
      expect(ok, hasLength(3));
      expect(ok[0], ok[1], reason: 'identical file is not copied twice');
      expect(ok[2], endsWith('revline_20261127_081004-2.revline'));
      expect(problems, hasLength(2));
      expect(problems.first, contains('photo.jpg'));
      expect(lib.entries, hasLength(2));
      expect(File(a).existsSync(), isTrue, reason: 'the original is left where it was');
      expect(lib.openPath, ok.last, reason: 'the last import opens');
    });

    test('a chosen folder is remembered and listed instead', () async {
      final lib = await library();
      final mine = Directory('${tmp.path}/nas')..createSync();
      writeFixture(mine, 'revline_20261127_081004.revline', syntheticDrive(minutes: 1));
      await lib.setDir(mine.path);
      expect(lib.entries, hasLength(1));
      final again = DriveLibrary(await SharedPreferences.getInstance());
      expect(await again.dir(), mine.path);
      await again.setDir(null);
      expect(again.usingDefaultDir, isTrue);
    });

    test('summaries are cached until the file changes', () async {
      final lib = await library();
      final dir = Directory(await lib.dir())..createSync(recursive: true);
      final p = writeFixture(dir, 'revline_20261127_081004.revline', syntheticDrive(minutes: 1, complete: false));
      await lib.refresh();
      expect(lib.entries.single.summary.complete, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      File(p).writeAsStringSync(syntheticDrive(minutes: 1));
      await lib.refresh();
      expect(lib.entries.single.summary.complete, isTrue);
    });
  });

  group('series path', () {
    double y(double v) => 100 - v;

    test('a time gap lifts the pen', () {
      final t = Float64List.fromList([0, 1, 2, 10, 11]);
      final v = Float64List.fromList([1, 2, 3, 4, 5]);
      final p = buildSeriesPath(t, v, 0, 0, 11, 1000, y, 2.0);
      expect(p.computeMetrics().length, 2);
    });

    test('zoomed out, a one-sample spike still shows', () {
      const n = 20000;
      final t = Float64List.fromList([for (var i = 0; i < n; i++) i * 0.1]);
      final v = Float64List.fromList([for (var i = 0; i < n; i++) i == 12345 ? 90.0 : 10.0]);
      final p = buildSeriesPath(t, v, 0, 0, t.last, 300, y, 2.0);
      expect(p.getBounds().top, closeTo(10, 0.01), reason: 'y(90) = 10 is the top of the path');
    });

    test('compare shift moves the line in time', () {
      final t = Float64List.fromList([0, 1, 2]);
      final v = Float64List.fromList([5, 5, 5]);
      final p = buildSeriesPath(t, v, 10, 0, 20, 200, y, 2.0);
      expect(p.getBounds().left, closeTo(100, 0.01));
    });

    test('dashes keep the extent', () {
      final p = ui.Path()
        ..moveTo(0, 0)
        ..lineTo(100, 0);
      expect(dashPath(p).getBounds().right, closeTo(96, 0.01), reason: '6 on / 4 off ends with a dash at 90–96');
    });

    test('elapsed time text', () {
      expect(formatElapsed(75.2), '1:15');
      expect(formatElapsed(75.25, precise: true), '1:15.3');
      expect(formatElapsed(3725), '1:02:05');
      expect(formatElapsed(-3), '−0:03');
    });
  });

  group('viewer', () {
    Future<(DriveLibrary, SettingsRepository)> pumpDrives(WidgetTester tester, {Size size = const Size(1440, 900)}) async {
      final made = await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final lib = DriveLibrary(prefs);
        final dir = Directory(await lib.dir())..createSync(recursive: true);
        writeFixture(dir, 'revline_20261127_081004.revline', syntheticDrive(minutes: 6));
        writeFixture(dir, 'revline_20261126_174200.revline',
            syntheticDrive(minutes: 5, started: DateTime(2026, 11, 26, 17, 42), seed: 2, withCodes: false));
        await lib.refresh();
        return (lib, SettingsRepository(prefs));
      });
      final (lib, settings) = made!;
      await tester.binding.setSurfaceSize(size);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(MultiProvider(
        providers: [ChangeNotifierProvider.value(value: settings), ChangeNotifierProvider.value(value: lib)],
        child: Builder(builder: (context) {
          final p = context.select<SettingsRepository, RevTokens>((s) => s.preset);
          return MaterialApp(theme: p.toTheme(), home: const Scaffold(body: DrivesView()));
        }),
      ));
      await settle(tester);
      return (lib, settings);
    }

    testWidgets('open a drive: strips, codes, freeze frame, readiness, info', (tester) async {
      final (lib, _) = await pumpDrives(tester);
      expect(find.textContaining('Fri 27 Nov 2026'), findsOneWidget);
      await tester.tap(find.textContaining('Fri 27 Nov 2026'));
      await settle(tester);
      expect(lib.openPath, endsWith('revline_20261127_081004.revline'));
      expect(find.byType(DriveChart), findsOneWidget);
      for (final label in ['RPM', 'Speed', 'Coolant temp', 'Voltage']) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      expect(find.text('Codes (2)'), findsOneWidget);
      expect(find.text('2 codes'), findsOneWidget);

      await tester.tap(find.text('Codes (2)'));
      await settle(tester);
      expect(find.text('P0301'), findsOneWidget);
      expect(find.text('P0441'), findsOneWidget);
      expect(find.textContaining('Check-engine light ON'), findsOneWidget);

      await tester.tap(find.text('Freeze frame'));
      await settle(tester);
      expect(find.textContaining('P0301'), findsWidgets);
      expect(find.text('Engine speed'), findsOneWidget);

      await tester.tap(find.text('Readiness'));
      await settle(tester);
      expect(find.textContaining('monitors complete'), findsOneWidget);

      await tester.tap(find.text('Info'));
      await settle(tester);
      expect(find.text(fixtureVin), findsOneWidget);
      expect(find.text('OBDLink MX+'), findsOneWidget);
    });

    testWidgets('hover sets the cursor and the strips read that moment', (tester) async {
      final (lib, _) = await pumpDrives(tester);
      lib.open(lib.entries.first.path);
      await settle(tester);
      expect(find.text('Move over the chart'), findsOneWidget);
      final chart = tester.getRect(find.byType(DriveChart));
      final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: Offset(chart.left + 172 + 300, chart.top + 40));
      await g.moveTo(Offset(chart.left + 172 + 520, chart.top + 40));
      await tester.pump();
      final state = tester.state<DriveChartState>(find.byType(DriveChart));
      expect(state.cursor, isNotNull);
      expect(find.text('Move over the chart'), findsNothing);
      expect(find.textContaining('08:1'), findsWidgets, reason: 'clock time of the cursor');
      await g.removePointer();
    });

    testWidgets('wheel zooms around the pointer; whole-drive button resets', (tester) async {
      final (lib, _) = await pumpDrives(tester);
      lib.open(lib.entries.first.path);
      await settle(tester);
      final state = tester.state<DriveChartState>(find.byType(DriveChart));
      final full = state.view.span;
      final chart = tester.getRect(find.byType(DriveChart));
      final at = Offset(chart.left + 172 + 200, chart.top + 50);
      tester.binding.handlePointerEvent(PointerScrollEvent(position: at, scrollDelta: const Offset(0, -400)));
      await tester.pump();
      expect(state.view.span, lessThan(full * 0.7));
      expect(find.textContaining('Showing'), findsOneWidget);
      await tester.tap(find.byTooltip('Show the whole drive (double-click, or 0)'));
      await tester.pump();
      expect(state.view.span, full);
    });

    testWidgets('compare overlays a second drive and shifts it', (tester) async {
      final (lib, _) = await pumpDrives(tester);
      lib.open(lib.entries.first.path);
      await settle(tester);
      await tester.tap(find.text('Compare…'));
      await settle(tester);
      await tester.tap(find.textContaining('Thu 26 Nov 2026').last);
      await settle(tester);
      expect(lib.comparePath, endsWith('revline_20261126_174200.revline'));
      expect(find.textContaining('Compared with Thu 26 Nov 2026'), findsOneWidget);
      final chart = tester.widget<DriveChart>(find.byType(DriveChart));
      expect(chart.channels.every((c) => c.hasB), isTrue);

      await tester.tap(find.text('+10'));
      await tester.tap(find.text('+1'));
      await tester.pump();
      expect(lib.compareShift, 11);
      expect(find.text('+11.0 s'), findsOneWidget);
      expect(tester.widget<DriveChart>(find.byType(DriveChart)).shift, 11);

      await tester.tap(find.byTooltip('Stop comparing'));
      await settle(tester);
      expect(lib.comparePath, isNull);
      expect(find.textContaining('Compared with'), findsNothing);
    });

    testWidgets('channel picker limits the strips', (tester) async {
      final (lib, _) = await pumpDrives(tester);
      lib.open(lib.entries.first.path);
      await settle(tester);
      expect(tester.widget<DriveChart>(find.byType(DriveChart)).channels, hasLength(7));
      await tester.tap(find.text('Channels'));
      await settle(tester);
      await tester.tap(find.text('None'));
      await tester.pump();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'RPM'));
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Speed'));
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(tester.widget<DriveChart>(find.byType(DriveChart)).channels.map((c) => c.key), ['0C', '0D']);
    });

    testWidgets('units follow Settings: metric as stored, imperial converted', (tester) async {
      final (lib, settings) = await pumpDrives(tester);
      lib.open(lib.entries.first.path);
      settings.setUnits(UnitSystem.metric);
      await settle(tester);
      ChartChannel speed() => tester.widget<DriveChart>(find.byType(DriveChart)).channels.firstWhere((c) => c.key == '0D');
      final s = DriveSession.parse(File(lib.entries.first.path).readAsStringSync());
      final i = s.length ~/ 2;
      expect(speed().unit, 'km/h');
      expect(speed().aV![i], s.series('0D')![i]);
      settings.setUnits(UnitSystem.imperial);
      await settle(tester);
      expect(speed().unit, 'mph');
      expect(speed().aV![i], closeTo(s.series('0D')![i] * 0.621371, 1e-6));
    });

    testWidgets('phone: the list opens a drive full screen', (tester) async {
      final (lib, _) = await pumpDrives(tester, size: const Size(412, 915));
      expect(find.byType(DriveViewer), findsNothing);
      await tester.tap(find.textContaining('Fri 27 Nov 2026'));
      await settle(tester);
      expect(find.byType(DriveViewerPage), findsOneWidget);
      expect(find.byType(DriveChart), findsOneWidget);
      expect(lib.openPath, isNotNull);
    });
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}
