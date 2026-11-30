// Renders real screenshots of the app (with real fonts) for visual review.
// Run: flutter test --update-goldens --tags shots test/screenshots_test.dart
@Tags(['shots'])
library;

import 'dart:async';
import 'dart:convert';

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/ui/features/packs/packs_view.dart';
import 'package:revline/ui/features/service/service_view.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/units.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shot_fonts.dart';

Future<void> _loadFonts() async {
  final dir = materialFontsDir();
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
  late PackRepository packs;

  Future<(SettingsRepository, VehicleRepository, CareRepository)> boot(WidgetTester tester, Size size) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs)..setUnits(UnitSystem.imperial);
    final care = CareRepository(prefs, imperial: true);
    final vehicle = VehicleRepository();
    // The garage follows the connection: the demo car is added and loaded,
    // and Care (set up below) belongs to it.
    care.garage.attach(vehicle);
    await tester.binding.setSurfaceSize(size);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: care),
        ChangeNotifierProvider.value(value: care.garage),
        ChangeNotifierProvider(create: (_) => LinkRepository()),
        ChangeNotifierProvider.value(value: vehicle),
        ChangeNotifierProvider.value(value: packs = PackRepository(prefs)),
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
    care.setOdometer(192015);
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

  testWidgets('studio night screens', (tester) async {
    final r = await boot(tester, const Size(1280, 820));
    final (settings, vehicle, _) = r;
    settings.setPreset(Presets.studioNight);
    for (final s in ['Live', 'Codes', 'Vehicle', 'Care', 'Settings']) {
      await go(tester, s);
    }
    for (final s in ['Live', 'Codes', 'Vehicle', 'Care', 'Settings']) {
      await go(tester, s);
      await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_night_${s.toLowerCase()}.png'));
    }
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('vw packs screens', (tester) async {
    final (settings, vehicle, _) = await boot(tester, const Size(1280, 820));
    settings.setPreset(Presets.studio);
    final tmp = Directory.systemTemp.createTempSync('shots_packs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
    // Synthetic pack (real packs are personal data and never live in the repo),
    // installed through the same path as a downloaded file.
    final pack = gzip.encode(utf8.encode(jsonEncode({
      'meta': {'format': 'revline-pack', 'schema': 1, 'id': 'vag', 'make': 'VAG', 'title': 'Volkswagen Group',
        'version': '2026.11.26', 'brands': ['Volkswagen', 'Audi', 'SEAT', 'Škoda'], 'wmi': ['WVW'],
        'counts': {'dtc': 3, 'obd_dtc': 1, 'adaptation': 4, 'actuator': 2, 'coding': 2, 'models': 2},
        'notice': 'Personal use only. Built from privately decoded data; do not redistribute.'},
      'dtc': [['P0171', 'Fuel Trim,Bank1:System Too Lean'], ['P0420', 'Catalyst System,Bank1:Efficiency Below Threshold'],
        ['U0100', 'Lost Communication With ECM/PCM "A"'], ['B1952', 'Seat Belt Switch Driver Side']],
      'obd_dtc': [['P0300', 'Random/Multiple Cylinder Misfire Detected']],
      'models': [['AN', 'CC (USA/CAN)', 2012], ['35', 'Passat CC', 2009]],
      'adaptation': [['0x02600ccc', 'Activation Of Start/Stop Function', 2527], ['0x02600ccd', 'Deactivation Of Start/Stop Function', 1210],
        ['0x026006c4', 'Production Mode', 4075], ['0x02601a11', 'Start/Stop Battery Threshold', 640]],
      'actuator': [['0x02600ca5', 'Fan 1 Control Circuit', 2891], ['0x02600ca2', 'Fuel Pump Electronics', 2031]],
      'coding': [['Param_StartStop', 'Start/stop system installed'], ['Param_Regio', 'Region code']],
    })));
    await tester.runAsync(() async {
      await packs.installBytes(pack);
      packs.setVin(DemoElm327.vin);
      await vehicle.scanModules();
    });
    await tester.pump(const Duration(milliseconds: 300));
    await go(tester, 'Codes');
    // Anchor on the scan card instead of a fixed scroll distance: the TP2.0
    // pass made the module list longer than it used to be.
    final list = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Scrollable').first;
    await tester.scrollUntilVisible(find.textContaining('modules answered'), 300, scrollable: list);
    await tester.ensureVisible(find.textContaining('modules answered'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Engine electronics'));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_modules.png'));
    // A module read over VW TP2.0: the demo comfort module with fault 01504.
    await tester.tap(find.text('Engine electronics'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(find.text('Comfort system central module'), 300, scrollable: list);
    await tester.ensureVisible(find.text('Comfort system central module'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Comfort system central module'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text('Comfort system central module'));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_modules_tp20.png'));
    await go(tester, 'Settings');
    unawaited(openDataPacks(tester.element(find.text('Settings').last)));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_packs.png'));
    await tester.tap(find.text('Browse reference'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tap(find.textContaining('Adaptations ('));
    await tester.enterText(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'TextField'), 'start stop');
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_reference.png'));
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('vw service screens', (tester) async {
    final (settings, vehicle, _) = await boot(tester, const Size(1280, 820));
    settings.setPreset(Presets.studio);
    final tmp = Directory.systemTemp.createTempSync('shots_service');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
    // Test fixture only: shows where manual notes appear. Real notes come from the owner's manuals.
    final pack = gzip.encode(utf8.encode(jsonEncode({
      'meta': {'format': 'revline-pack', 'schema': 1, 'id': 'vag', 'make': 'VAG', 'title': 'Volkswagen Group',
        'version': '2026.11.26', 'wmi': ['WVW']},
      'guides': [
        {'slot': 'epb_open', 'title': 'Sample manual note (test fixture)',
         'cautions': ['Cautions from your workshop manual appear here.'],
         'steps': ['Manual steps appear here, in order.', 'Each note keeps its page reference.'],
         'source': 'sample.pdf p.1'},
        {'slot': 'readiness', 'title': 'Sample drive cycle (test fixture)',
         'cautions': ['Requirements from the manual appear here.'],
         'steps': ['Idle 2-3 minutes.', 'Drive steadily, then idle again.'], 'source': 'sample.pdf p.2'},
      ],
      // Test fixture only: a captured draft (not verified) to show the read-only check.
      'service': [
        {'id': 'capture_inspection', 'slot': 'inspection_reset', 'title': 'Inspection reset (captured)', 'verified': false,
         'source': 'capture:sample.log', 'models': ['AN'],
         'module': {'address': '17', 'name': 'Instrument cluster', 'tx': '714', 'rx': '77E'},
         'steps': [
           {'say': 'Extended diagnostic session', 'req': '1003', 'expect': '5003', 'kind': 'session'},
           {'say': 'Read data 0x2204', 'req': '222204', 'expect': '622204', 'kind': 'read'},
           {'say': 'Read data 0xF187', 'req': '22F187', 'expect': '62F187', 'kind': 'read'},
           {'say': 'Write data 0x2204 = 0000', 'req': '2E22040000', 'expect': '6E2204', 'kind': 'write'},
         ],
         'captured': [
           {'t': 0, 'req': '1003', 'resp': ['5003003201F4']},
           {'t': 0.1, 'req': '222204', 'resp': ['6222040866']},
           {'t': 0.2, 'req': '22F187', 'resp': ['62F1873343303932303931304B']},
           {'t': 0.3, 'req': '2E22040000', 'resp': ['6E2204']},
         ]},
      ],
    })));
    await tester.runAsync(() async {
      await packs.installBytes(pack);
      packs.setVin(DemoElm327.vin);
      vehicle.setDemoEngine(false);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await vehicle.checkServiceConditions();
      await vehicle.runService(demoServiceFunctions.firstWhere((f) => f.slot == 'oil_reset'));
    });
    await go(tester, 'Service');
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_service.png'));
    final list = find.descendant(
        of: find.byType(ServiceView), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Scrollable'));
    await tester.scrollUntilVisible(find.text('Manual notes'), 200, scrollable: list.first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Manual notes'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(find.text('Battery registration'), 200, scrollable: list.first);
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_service_epb.png'));
    final epbRun = find.byKey(const ValueKey('run-epb_open'));
    await tester.ensureVisible(epbRun);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(epbRun);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tap(find.textContaining('I’ve read the warning'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_service_confirm.png'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    // Captured draft: read-only check against the (demo) car.
    final draft = packs.active!.data.services.single;
    await tester.runAsync(() => vehicle.checkDraftReads(draft));
    await tester.scrollUntilVisible(find.textContaining('Captured draft'), 200, scrollable: list.first);
    await tester.drag(list.first, const Offset(0, 160));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_service_draft.png'));
    // Readiness: manual drive cycle from the pack.
    await go(tester, 'Vehicle');
    // The Readiness tile opens the car's Codes tab (codes + readiness).
    await tester.tap(find.text('Readiness'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.textContaining('manual drive cycle'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Scrollable').first, const Offset(0, -420));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/studio_readiness_drivecycle.png'));
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });

  // Owner's private VAG pack (never committed); goldens go to shots_private/ (git-ignored).
  final realPack = File('/home/claude/vagpack/revline-vag.pack');
  testWidgets('real vag pack screens', (tester) async {
    final (settings, vehicle, care) = await boot(tester, const Size(1280, 820));
    settings.setPreset(Presets.studio);
    final tmp = Directory.systemTemp.createTempSync('shots_real');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
    await tester.runAsync(() async {
      await packs.installBytes(realPack.readAsBytesSync());
      packs.setVin(DemoElm327.vin);
      vehicle.setDemoEngine(false);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await vehicle.checkServiceConditions();
    });
    await go(tester, 'Service');
    final list = find.descendant(
        of: find.byType(ServiceView), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Scrollable'));
    final epb = find.descendant(of: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_SlotCard' && (w as dynamic).slot.slot == 'epb_open'), matching: find.text('Manual notes'));
    await tester.scrollUntilVisible(epb, 200, scrollable: list.first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(epb);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(find.text('Rear brake pads, removing — pistons driven back with the tester'), 200, scrollable: list.first);
    await tester.drag(list.first, const Offset(0, 120));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots_private/real_service_epb.png'));
    await go(tester, 'Care');
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots_private/real_care_offer.png'));
    await tester.tap(find.text('Use it'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots_private/real_care_dialog.png'));
    await tester.tap(find.text('Use this schedule'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await expectLater(find.byType(RevlineApp), matchesGoldenFile('shots_private/real_care_applied.png'));
    expect(care.scheduleSource, contains('MY 2014 USA'));
    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  }, skip: !realPack.existsSync());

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
