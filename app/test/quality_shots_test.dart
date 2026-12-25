// Screenshots for PROD-040.47: drive quality badges, the System tab and the
// low-quality pop-up. Run: flutter test --update-goldens --run-skipped --tags shots test/quality_shots_test.dart
@Tags(['shots'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/drive_library.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/drives/drives_view.dart';
import 'package:revline/ui/features/record/quality_popup.dart';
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
  await load('monospace', ['Roboto-Regular.ttf']);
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
  tearDownAll(() => RevTokens.debugFontFamily = null);
  late Directory tmp;
  setUp(() {
    tmp = Directory('${Directory.systemTemp.path}/revline_quality_shots');
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    tmp.createSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  testWidgets('desktop: drive list badges and the System tab', (tester) async {
    final made = await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({'preset': Presets.studioNight.id});
      final prefs = await SharedPreferences.getInstance();
      final lib = DriveLibrary(prefs);
      final dir = Directory(await lib.dir())..createSync(recursive: true);
      writeFixture(dir, 'revline_20261212_090000.revline', qualityDrive(system: true));
      writeFixture(dir, 'revline_20261211_180000.revline', qualityDrive(fresh: .84, started: DateTime(2026, 12, 11, 18)));
      writeFixture(dir, 'revline_20261210_080000.revline', qualityDrive(fresh: .71, started: DateTime(2026, 12, 10, 8)));
      await lib.refresh();
      return (lib, SettingsRepository(prefs));
    });
    final (lib, settings) = made!;
    await tester.binding.setSurfaceSize(const Size(1280, 760));
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider.value(value: settings), ChangeNotifierProvider.value(value: lib)],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: Presets.studioNight.toTheme(),
        home: const Scaffold(body: DrivesView()),
      ),
    ));
    await _settle(tester);
    await tester.tap(find.textContaining('12 Dec 2026'));
    await _settle(tester);
    await tester.tap(find.text('System'));
    await _settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/drive_viewer_system_tab.png'));
  });

  testWidgets('phone: low-quality pop-up', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 900));
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: Presets.studioNight.toTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showQualityPopup(context, const QualityLow(12, 6, 18, 4), const ['MAF', 'Fuel trim B1', 'O2 S1'],
                  onStop: () {}, onSettings: () {}, onMute: () {}),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await _settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/quality_popup_phone.png'));
  });
}
