// Screenshots of the drive viewer, for visual review.
// Run: flutter test --update-goldens --tags shots test/drives_shots_test.dart
@Tags(['shots'])
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/drive_library.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/units.dart';
import 'package:revline/ui/features/drives/drive_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'drive_fixtures.dart';
import 'shot_fonts.dart';

Future<void> _loadFonts() async {
  final dir = materialFontsDir();
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(Future.value(ByteData.view(File('$dir/$f').readAsBytesSync().buffer)));
    }
    await l.load();
  }

  const roboto = ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf'];
  await load('Roboto', roboto);
  await load('FlutterTest', roboto);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  final dm = FontLoader('DMSans')..addFont(Future.value(ByteData.view(File('assets/fonts/DMSans.ttf').readAsBytesSync().buffer)));
  await dm.load();
  RevTokens.debugFontFamily = 'Roboto';
}

Future<void> _settle(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  late Directory tmp;

  setUp(() {
    // Fixed name: the folder path is on screen, so a random one would change every shot.
    tmp = Directory('${Directory.systemTemp.path}/revline_shots');
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    tmp.createSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<DriveLibrary> pumpApp(WidgetTester tester, Size size, String preset, {UnitSystem units = UnitSystem.metric}) async {
    final made = await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs)
        ..setPreset(Presets.byId(preset))
        ..setUnits(units);
      final lib = DriveLibrary(prefs);
      final dir = Directory(await lib.dir())..createSync(recursive: true);
      writeFixture(dir, 'revline_20261127_081004.revline', syntheticDrive());
      writeFixture(dir, 'revline_20261126_174211.revline',
          syntheticDrive(started: DateTime(2026, 11, 26, 17, 42, 11), minutes: 13, seed: 2, withCodes: false, withDrop: false));
      writeFixture(dir, 'revline_20261125_075530.revline',
          syntheticDrive(started: DateTime(2026, 11, 25, 7, 55, 30), minutes: 22, seed: 3, withCodes: false, complete: false));
      writeFixture(dir, 'revline_20261124_120000.revline',
          syntheticDrive(started: DateTime(2026, 11, 24, 12), minutes: 4, seed: 4, demo: true, vin: 'WVWBN7AN7EE512345'));
      writeFixture(dir, 'revline_20261101_090000.csv', oldCsv);
      await lib.refresh();
      return (prefs, settings, lib);
    });
    final (prefs, settings, lib) = made!;
    final care = CareRepository(prefs, imperial: units == UnitSystem.imperial);
    await tester.binding.setSurfaceSize(size);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: care),
        ChangeNotifierProvider.value(value: care.garage),
        ChangeNotifierProvider(create: (_) => LinkRepository()),
        ChangeNotifierProvider.value(value: VehicleRepository()),
        ChangeNotifierProvider.value(value: PackRepository(prefs)),
        ChangeNotifierProvider.value(value: lib),
      ],
      child: const RevlineApp(),
    ));
    await _settle(tester);
    return lib;
  }

  Future<void> hoverChart(WidgetTester tester, double frac, {double labelW = 172, double readoutW = 116}) async {
    final r = tester.getRect(find.byType(DriveChart));
    final x = r.left + labelW + (r.width - labelW - readoutW) * frac;
    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: Offset(x, r.top + 30));
    await g.moveTo(Offset(x + 1, r.top + 31));
    await tester.pump();
  }

  testWidgets('desktop (Studio): drive compared with another, cursor on a link drop', (tester) async {
    final lib = await pumpApp(tester, const Size(1440, 900), 'studio');
    await tester.tap(find.text('Drives'));
    await _settle(tester);
    lib.open(lib.entries.firstWhere((e) => e.name.startsWith('revline_20261127')).path);
    await _settle(tester);
    lib.compare(lib.entries.firstWhere((e) => e.name.startsWith('revline_20261126')).path);
    lib.shiftCompare(4);
    await _settle(tester);
    await hoverChart(tester, 0.40);
    await _settle(tester, 3);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/drives_desktop_compare.png'));
  });

  testWidgets('desktop (Studio): zoomed in to the link drop', (tester) async {
    final lib = await pumpApp(tester, const Size(1440, 900), 'studio');
    await tester.tap(find.text('Drives'));
    await _settle(tester);
    lib.open(lib.entries.firstWhere((e) => e.name.startsWith('revline_20261127')).path);
    await _settle(tester);
    final st = tester.state<DriveChartState>(find.byType(DriveChart));
    final drop = 14 * 60 * 0.42;
    for (var i = 0; i < 6; i++) {
      st.zoomAround(drop, 0.55);
    }
    await tester.pump();
    await hoverChart(tester, 0.62);
    await _settle(tester, 3);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/drives_desktop_zoom.png'));
  });

  testWidgets('desktop (Garage, mph): codes recorded with the drive', (tester) async {
    final lib = await pumpApp(tester, const Size(1280, 800), 'garage', units: UnitSystem.imperial);
    await tester.tap(find.text('Drives'));
    await _settle(tester);
    lib.open(lib.entries.firstWhere((e) => e.name.startsWith('revline_20261127')).path);
    await _settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/drives_desktop_garage.png'));
    await tester.tap(find.text('Codes (2)'));
    await _settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/drives_desktop_codes.png'));
  });

  testWidgets('phone: drive list and one drive', (tester) async {
    await pumpApp(tester, const Size(412, 915), 'garage');
    await tester.tap(find.text('More'));
    await _settle(tester);
    await tester.tap(find.text('Drives'));
    await _settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/drives_phone_list.png'));
    await tester.tap(find.textContaining('Fri 27 Nov 2026'));
    await _settle(tester);
    await tester.tapAt(tester.getRect(find.byType(DriveChart)).topLeft + const Offset(112 + 150, 40));
    await _settle(tester, 3);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/drives_phone_viewer.png'));
  });
}
