// Screenshots of the top bar: details panel and REC pill, for visual review.
// Run: flutter test --update-goldens --tags shots test/header_shots_test.dart
@Tags(['shots'])
library;

import 'dart:io';

import 'package:flutter/painting.dart' show debugDisableShadows;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Size, ValueKey;
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/units.dart';
import 'package:revline/ui/features/record/record_pill.dart';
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

void main() {
  setUpAll(_loadFonts);
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rev_header_shots_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(SettingsRepository, VehicleRepository)> boot(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs)..setUnits(UnitSystem.imperial);
    final care = CareRepository(prefs, imperial: true);
    final vehicle = VehicleRepository()
      ..drivesDir = (() async => '${tmp.path}/drives')
      ..csvDir = (() async => '${tmp.path}/csv');
    care.garage.attach(vehicle);
    await tester.binding.setSurfaceSize(phone);
    tester.view.devicePixelRatio = 1.0;
    // A phone's status bar and gesture bar, so the bars sit like on the device.
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
    tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 16);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: care.garage),
        ChangeNotifierProvider.value(value: care),
        ChangeNotifierProvider(create: (_) => LinkRepository()),
        ChangeNotifierProvider.value(value: vehicle),
        ChangeNotifierProvider.value(value: PackRepository(prefs)),
      ],
      child: const RevlineApp(),
    ));
    settings.setPreset(Presets.garage);
    return (settings, vehicle);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> connect(WidgetTester tester, VehicleRepository v, TransportSpec spec) async {
    await tester.runAsync(() async {
      await v.connect(spec);
      for (var i = 0; i < 300 && !v.isConnected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await settle(tester);
  }

  Future<void> shot(WidgetTester tester, String name) =>
      expectLater(find.byType(RevlineApp), matchesGoldenFile('shots/$name.png'));

  final bar = find.byKey(const ValueKey('header-details'));

  testWidgets('phone: not connected', (tester) async {
    await boot(tester);
    await settle(tester);
    await shot(tester, 'header_phone_idle');
  });

  testWidgets('phone: demo car — closed, open, recording', (tester) async {
    RecGlow.debugPhase = 1;
    addTearDown(() => RecGlow.debugPhase = null);
    final (settings, v) = await boot(tester);
    await connect(tester, v, TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
    await shot(tester, 'header_phone_closed');
    await tester.tap(bar);
    await settle(tester);
    await shot(tester, 'header_phone_open');
    await tester.tap(bar);
    await settle(tester);
    await tester.runAsync(() async {
      await v.startLog([pidById[0x0C]!, pidById[0x0D]!], const Units(UnitSystem.imperial));
      await Future<void>.delayed(const Duration(milliseconds: 1600));
    });
    // Tests draw shadows as flat blocks by default; the glow is a blurred
    // shadow, so turn real shadows on and hold the pulse at its brightest.
    debugDisableShadows = false;
    await settle(tester);
    await shot(tester, 'header_phone_recording');
    // Studio preset: its Record pill glows the same way; the panel opens too.
    settings.setPreset(Presets.studio);
    await settle(tester);
    await shot(tester, 'header_phone_studio_recording');
    debugDisableShadows = true;
    await tester.runAsync(() => v.stopLog());
    await tester.tap(bar);
    await settle(tester);
    await shot(tester, 'header_phone_studio_open');
    await tester.tap(bar);
    await settle(tester);
    await tester.runAsync(() => v.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: USB adapter shows its serial speed', (tester) async {
    final (_, v) = await boot(tester);
    await connect(
      tester,
      v,
      TransportSpec(
        'OBDLink EX',
        () => SerialObdTransport(DemoSerialLink(adapterBaud: 115200, latency: const Duration(milliseconds: 1)), name: 'OBDLink EX'),
      ),
    );
    await tester.tap(bar);
    await settle(tester);
    await shot(tester, 'header_phone_open_usb');
    await tester.tap(bar);
    await settle(tester);
    await tester.runAsync(() => v.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: Studio Night record menu with a benchmark (PROD-040.18)', (tester) async {
    final (settings, v) = await boot(tester);
    settings.setPreset(Presets.studioNight);
    await connect(tester, v, TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
    settings.saveBench(BenchResult(adapterKey: v.currentAdapterKey, at: DateTime.now(), car: '', quick: true, demo: false, steps: const [
      BenchStep(sensors: 1, hz: 14, meanReplyMs: 0, p95CycleMs: 0, timeouts: 0, noData: 0, perPidMs: {}),
      BenchStep(sensors: 4, hz: 9, meanReplyMs: 0, p95CycleMs: 0, timeouts: 0, noData: 0, perPidMs: {}),
      BenchStep(sensors: 16, hz: 2.1, meanReplyMs: 0, p95CycleMs: 0, timeouts: 0, noData: 0, perPidMs: {}),
    ]));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('rec-menu')));
    await settle(tester);
    await shot(tester, 'record_menu_phone_studio_night');
    await tester.tapAt(const Offset(5, 880));
    await settle(tester);
    await tester.runAsync(() => v.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });
}
