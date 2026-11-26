// Renders real screenshots of the app (with real fonts) for visual review.
// Run: flutter test --update-goldens --tags shots test/screenshots_test.dart
@Tags(['shots'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/units.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _loadFonts() async {
  const dir = '/opt/flutter/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      final bytes = File('$dir/$f').readAsBytesSync();
      l.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await l.load();
  }

  const roboto = ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Light.ttf', 'Roboto-Black.ttf'];
  await load('Roboto', roboto);
  // Text with no explicit family uses the test engine's default family.
  await load('FlutterTest', roboto);
  await load('monospace', ['Roboto-Regular.ttf', 'Roboto-Bold.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  // The Studio preset's bundled typeface.
  final dm = FontLoader('DMSans')..addFont(Future.value(ByteData.view(File('assets/fonts/DMSans.ttf').readAsBytesSync().buffer)));
  await dm.load();
  RevTokens.debugFontFamily = 'Roboto';
}

void main() {
  setUpAll(_loadFonts);

  Future<(SettingsRepository, VehicleRepository, CareRepository)> boot(WidgetTester tester, Size size) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs)..setUnits(UnitSystem.imperial);
    final care = CareRepository(prefs, imperial: true)..setOdometer(192015);
    final vehicle = VehicleRepository();
    await tester.binding.setSurfaceSize(size);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: care),
        ChangeNotifierProvider(create: (_) => LinkRepository()),
        ChangeNotifierProvider.value(value: vehicle),
      ],
      child: const RevlineApp(),
    ));
    await tester.runAsync(() async {
      await vehicle.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      for (var i = 0; i < 200 && !vehicle.isConnected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      // Let the simulated drive cycle reach a pull with the engine warm-ish.
      await Future<void>.delayed(const Duration(milliseconds: 2500));
    });
    // Seed realistic Care history so bars show.
    final now = DateTime.now();
    final odo = care.odometerKm!;
    care.recordService('oil', km: odo - 6400, date: now.subtract(const Duration(days: 120)));
    care.recordService('air', km: odo - 26000, date: now.subtract(const Duration(days: 500)));
    care.recordService('rotate', km: odo - 7600, date: now.subtract(const Duration(days: 150)));
    await tester.runAsync(() => vehicle.readCodes().timeout(const Duration(seconds: 5), onTimeout: () {}));
    return (settings, vehicle, care);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> go(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await settle(tester);
  }

  testWidgets('tablet screens per preset', (tester) async {
    final r = await boot(tester, const Size(1280, 820));
    final (settings, vehicle, _) = r;
    for (final p in Presets.all) {
      settings.setPreset(p);
      await go(tester, 'Live');
      await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/tablet_live_${p.id}.png'));
    }
    settings.setPreset(Presets.garage);
    for (final s in ['Codes', 'Vehicle', 'Care', 'Terminal', 'Settings', 'Link']) {
      await go(tester, s);
      await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/tablet_${s.toLowerCase()}_garage.png'));
    }
    settings.setPreset(Presets.studio);
    await go(tester, 'Care');
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/tablet_care_studio.png'));
    await go(tester, 'Dash');
    for (final skin in DashSkin.values) {
      settings.setDashSkin(skin);
      await settle(tester);
      await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/dash_${skin.name}.png'));
    }
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('studio screens', (tester) async {
    final r = await boot(tester, const Size(1280, 820));
    final (settings, vehicle, _) = r;
    settings.setPreset(Presets.studio);
    // Warm-up pass so every screen has laid out once with the bundled font.
    for (final s in ['Live', 'Codes', 'Vehicle', 'Care', 'Settings']) {
      await go(tester, s);
    }
    for (final s in ['Live', 'Codes', 'Vehicle', 'Care', 'Settings']) {
      await go(tester, s);
      await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_${s.toLowerCase()}.png'));
    }
    // New in 0.1.3: Trip tab (trip computer + 0–60) and the Alarms settings.
    await go(tester, 'Live');
    await tester.tap(find.text('Trip'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump(const Duration(milliseconds: 600));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_trip.png'));
    await tester.tap(find.text('Gauges'));
    await go(tester, 'Settings');
    await tester.drag(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Scrollable').first, const Offset(0, -1100));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_alarms.png'));
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone screens', (tester) async {
    final r = await boot(tester, const Size(412, 900));
    final (settings, vehicle, _) = r;
    for (final p in [Presets.telemetry, Presets.glass, Presets.workshop]) {
      settings.setPreset(p);
      await go(tester, 'Live');
      await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/phone_live_${p.id}.png'));
      await tester.tap(find.text(p.id == 'telemetry' ? 'TRIP' : 'Trip'));
      await tester.pump(const Duration(milliseconds: 600));
      await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/phone_trip_${p.id}.png'));
      await tester.tap(find.text(p.id == 'telemetry' ? 'GAUGES' : 'Gauges'));
      await tester.pump(const Duration(milliseconds: 300));
    }
    settings.setPreset(Presets.garage);
    await go(tester, 'Care');
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/phone_care_garage.png'));
    await go(tester, 'Codes');
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/phone_codes_garage.png'));
    settings.setPreset(Presets.workshop);
    await go(tester, 'More');
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/phone_more_workshop.png'));
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });
}
