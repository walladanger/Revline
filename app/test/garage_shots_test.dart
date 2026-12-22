// Screenshots of the garage (Vehicle tab) for visual review.
// Run: flutter test --update-goldens --tags shots test/garage_shots_test.dart
@Tags(['shots'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ListView, Scrollable, Size, ValueKey;
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/garage_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/frame_stats.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/shell.dart';
import 'package:revline/ui/core/units.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  const roboto = ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Light.ttf', 'Roboto-Black.ttf'];
  await load('Roboto', roboto);
  await load('FlutterTest', roboto);
  await load('monospace', ['Roboto-Regular.ttf', 'Roboto-Bold.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  final dm = FontLoader('DMSans')..addFont(Future.value(ByteData.view(File('assets/fonts/DMSans.ttf').readAsBytesSync().buffer)));
  await dm.load();
  RevTokens.debugFontFamily = 'Roboto';
}

const phone = Size(412, 915);
const desktop = Size(1280, 820);

/// Warwick's cars as they'd look after a few weeks of use.
void _seed(GarageRepository g, {bool many = false}) {
  final now = DateTime.now();
  double mi(double m) => m * kmPerMile;

  final a5 = g.addManual(vin: 'WAULFAFR4EA054648', model: 'A5', engine: '2.0 TFSI', odometerKm: mi(119313));
  a5.lastSeen = now.subtract(const Duration(days: 2));
  a5.care.odometerUpdated = now.subtract(const Duration(days: 2));
  a5.care.odometerSource = 'trip';
  a5.care.items = [
    for (final i in a5.care.items)
      switch (i.id) {
        'oil' => i.copyWith(lastKm: mi(115600), lastDate: now.subtract(const Duration(days: 100))),
        'air' => i.copyWith(lastKm: mi(104800), lastDate: now.subtract(const Duration(days: 420))),
        'rotate' => i.copyWith(lastKm: mi(114600), lastDate: now.subtract(const Duration(days: 110))),
        'brakefluid' => i.copyWith(lastDate: now.subtract(const Duration(days: 640))),
        'cabin' => i.copyWith(lastKm: mi(110000), lastDate: now.subtract(const Duration(days: 300))),
        _ => i,
      },
  ];
  a5.snapshot
    ..ecuName = '8K5907115N 2.0l R4/4V TF'
    ..calId = '8K5115N 0005AVCB'
    ..protocol = 'ISO 15765-4 (CAN 11/500)'
    ..adapter = 'IOS-Vlink'
    ..link = 'Bluetooth LE'
    ..adapterVersion = 'ELM327 v2.3'
    ..supportedCount = 40
    ..identityAt = now.subtract(const Duration(days: 2))
    ..voltage = 12.4
    ..voltageAt = now.subtract(const Duration(days: 2))
    ..dtcs = [Dtc('P2177', DtcKind.stored), Dtc('P000B', DtcKind.pending)]
    ..codesAt = now.subtract(const Duration(days: 2))
    ..readiness = MonitorStatus(milOn: false, dtcCount: 1, isDiesel: false, monitors: {
      'Misfire': (true, true),
      'Fuel system': (true, true),
      'Components': (true, true),
      'Catalyst': (true, true),
      'Evaporative system': (true, false),
      'Oxygen sensor': (true, true),
      'Oxygen sensor heater': (true, true),
      'EGR / VVT system': (true, true),
    })
    ..readinessAt = now.subtract(const Duration(days: 2));

  final cc = g.addManual(vin: 'WVWBN7AN0EE200417', model: 'CC', engine: '2.0 TSI', odometerKm: mi(84210));
  cc.lastSeen = now.subtract(const Duration(days: 19));
  cc.care.odometerUpdated = now.subtract(const Duration(days: 19));
  cc.care.items = [
    for (final i in cc.care.items)
      switch (i.id) {
        'oil' => i.copyWith(lastKm: mi(80500), lastDate: now.subtract(const Duration(days: 150))),
        'air' => i.copyWith(lastKm: mi(75000), lastDate: now.subtract(const Duration(days: 300))),
        'rotate' => i.copyWith(lastKm: mi(80500), lastDate: now.subtract(const Duration(days: 150))),
        'brakefluid' => i.copyWith(lastDate: now.subtract(const Duration(days: 200))),
        _ => i,
      },
  ];
  cc.snapshot
    ..protocol = 'ISO 15765-4 (CAN 11/500)'
    ..adapter = 'IOS-Vlink'
    ..link = 'Bluetooth LE'
    ..voltage = 12.6
    ..voltageAt = now.subtract(const Duration(days: 19))
    ..dtcs = []
    ..codesAt = now.subtract(const Duration(days: 19));

  if (many) {
    final golf = g.addManual(nickname: 'Shop Golf', vin: 'WVWZZZAUZGW301122', model: 'Golf', engine: '1.8 TSI', odometerKm: mi(42015));
    golf.care.items = [
      for (final i in golf.care.items) i.id == 'oil' ? i.copyWith(lastKm: mi(41000), lastDate: now.subtract(const Duration(days: 40))) : i,
    ];
    final truck = g.addManual(nickname: 'Farm truck', make: 'Ford', model: 'F-150', year: 2009, odometerKm: mi(211400));
    truck.care.items = [
      for (final i in truck.care.items) i.id == 'oil' ? i.copyWith(lastKm: mi(205000), lastDate: now.subtract(const Duration(days: 230))) : i,
    ];
  }
  g.load(a5.id);
  g.changed();
}

void main() {
  setUpAll(_loadFonts);

  Future<(SettingsRepository, GarageRepository, VehicleRepository)> boot(WidgetTester tester, Size size,
      {bool many = false, bool seed = true}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs)..setUnits(UnitSystem.imperial);
    final care = CareRepository(prefs, imperial: true);
    final garage = care.garage..autoReadDelay = const Duration(milliseconds: 50);
    if (seed) _seed(garage, many: many);
    final vehicle = VehicleRepository();
    garage.attach(vehicle);
    await tester.binding.setSurfaceSize(size);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: garage),
        ChangeNotifierProvider.value(value: care),
        ChangeNotifierProvider(create: (_) => LinkRepository()),
        ChangeNotifierProvider.value(value: vehicle),
        ChangeNotifierProvider.value(value: PackRepository(prefs)),
      ],
      child: const RevlineApp(),
    ));
    return (settings, garage, vehicle);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> go(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await settle(tester);
  }

  Future<void> shot(WidgetTester tester, String name) =>
      expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/$name.png'));

  testWidgets('phone: car picture turned to the angled view', (tester) async {
    final (settings, garage, _) = await boot(tester, phone);
    settings.setPreset(Presets.garage);
    await go(tester, 'Vehicle');
    await tester.tap(find.byKey(ValueKey('car-turn-${garage.loaded!.id}')));
    await settle(tester);
    await shot(tester, 'garage_phone_angled');
  });

  testWidgets('phone: two cars, not connected', (tester) async {
    final (settings, garage, _) = await boot(tester, phone);
    settings.setPreset(Presets.garage);
    await go(tester, 'Vehicle');
    await shot(tester, 'garage_phone_two_cars');
    // Scroll to the second car.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -640));
    await settle(tester);
    await shot(tester, 'garage_phone_two_cars_scrolled');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await settle(tester);
    final a5 = garage.loaded!;
    await tester.tap(find.byKey(ValueKey('car-tab-Codes')).first);
    await settle(tester);
    await shot(tester, 'garage_phone_codes_tab');
    await tester.tap(find.byKey(ValueKey('car-tab-Details')).first);
    await settle(tester);
    await shot(tester, 'garage_phone_details_tab');
    await tester.tap(find.byKey(ValueKey('car-tab-Service')).first);
    await settle(tester);
    await shot(tester, 'garage_phone_service_tab');
    expect(a5.id, 'WAULFAFR4EA054648');
    // Care and Codes follow the loaded car while offline.
    await go(tester, 'Care');
    await shot(tester, 'garage_phone_care_follows');
    await go(tester, 'Codes');
    await shot(tester, 'garage_phone_codes_offline');
  });

  testWidgets('phone: four cars start minimised', (tester) async {
    final (settings, _, _) = await boot(tester, phone, many: true);
    settings.setPreset(Presets.garage);
    await go(tester, 'Vehicle');
    await shot(tester, 'garage_phone_minimised');
  });

  testWidgets('phone: connected to the demo', (tester) async {
    final (settings, garage, vehicle) = await boot(tester, phone);
    settings.setPreset(Presets.garage);
    await tester.runAsync(() async {
      await vehicle.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      for (var i = 0; i < 300 && (garage.connected?.snapshot.dtcs == null); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    garage.setOpen(garage.connectedId!, true);
    await go(tester, 'Vehicle');
    await shot(tester, 'garage_phone_connected');
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: empty garage', (tester) async {
    final (settings, _, _) = await boot(tester, phone, seed: false);
    settings.setPreset(Presets.garage);
    await go(tester, 'Vehicle');
    await shot(tester, 'garage_phone_empty');
    await tester.tap(find.text('Add a car'));
    await settle(tester);
    await shot(tester, 'garage_phone_add_car');
  });

  testWidgets('desktop: studio preset, three cars', (tester) async {
    final (settings, garage, _) = await boot(tester, desktop, many: true);
    settings.setPreset(Presets.studio);
    garage.setOpen(garage.loadedId!, true);
    await go(tester, 'Vehicle');
    await go(tester, 'Vehicle');
    await shot(tester, 'garage_studio');
  });

  testWidgets('phone: see-through bars, content scrolled under them', (tester) async {
    final (settings, garage, vehicle) = await boot(tester, phone, many: true);
    // A phone's status bar and gesture bar, so the bars sit like on the device.
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
    tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 16);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    settings.setPreset(Presets.garage);
    await settle(tester);
    await go(tester, 'Care');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -260));
    await settle(tester);
    await shot(tester, 'glass_phone_care_scrolled');
    await go(tester, 'Vehicle');
    garage.setAllOpen(true);
    await settle(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -330));
    await settle(tester);
    await shot(tester, 'glass_phone_vehicle_scrolled');
    await tester.runAsync(() async {
      await vehicle.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      for (var i = 0; i < 300 && !vehicle.isConnected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await go(tester, 'Live');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -150));
    await settle(tester);
    await shot(tester, 'glass_phone_live_scrolled');
    settings.setPreset(Presets.studio);
    await settle(tester);
    await shot(tester, 'glass_phone_live_studio');
    settings.setPreset(Presets.studioNight);
    await settle(tester);
    await shot(tester, 'glass_phone_live_studio_night');
    settings.setPreset(Presets.glass);
    await settle(tester);
    await shot(tester, 'glass_phone_live_glass');
    // The cost meter in Settings, filled with example timings.
    settings.setPreset(Presets.garage);
    final fs = FrameStats.instance..reset();
    for (final (on, raster) in [(true, 5200), (false, 3900)]) {
      fs.glassOn = on;
      for (var i = 0; i < 900; i++) {
        fs.record(
          build: const Duration(microseconds: 1800),
          raster: Duration(microseconds: raster + (i % 7) * 120),
          total: Duration(microseconds: raster + 3000 + (i % 50 == 0 ? 9000 : 0)),
        );
      }
    }
    ShellNav.of(tester.element(find.text('More').last)).go(Section.settings);
    await settle(tester);
    for (var i = 0; i < 15 && find.text('Reset measurements').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await settle(tester);
    }
    await tester.ensureVisible(find.text('See-through bars'));
    await settle(tester);
    await tester.drag(find.byType(ListView).first, const Offset(0, 260));
    await settle(tester);
    await shot(tester, 'glass_phone_settings_cost');
    fs.reset();
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });
}
