import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/garage_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/units.dart';
import 'package:revline/ui/features/connect/connect_sheet.dart';
import 'package:revline/ui/features/connect/connection_details.dart';
import 'package:revline/ui/features/record/record_pill.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _waitConnected(VehicleRepository v) async {
  for (var i = 0; i < 300 && !v.isConnected; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(v.isConnected, isTrue);
}

void main() {
  group('protocol facts', () {
    test('shortProtocol keeps the part a phone has room for', () {
      expect(shortProtocol('ISO 15765-4 (CAN 11/500)'), 'CAN 11/500');
      expect(shortProtocol('ISO 14230-4 (KWP FAST)'), 'KWP FAST');
      expect(shortProtocol('SAE J1850 PWM'), 'J1850 PWM');
      expect(shortProtocol('ISO 9141-2'), 'ISO 9141-2');
      expect(shortProtocol('Connected'), 'Connected');
    });

    test('bus speed per protocol', () {
      expect(busSpeedOf(ObdProtocol.can11_500), '500 kbit/s');
      expect(busSpeedOf(ObdProtocol.can29_500), '500 kbit/s');
      expect(busSpeedOf(ObdProtocol.can11_250), '250 kbit/s');
      expect(busSpeedOf(ObdProtocol.can29_250), '250 kbit/s');
      expect(busSpeedOf(ObdProtocol.j1939), '250 kbit/s');
      expect(busSpeedOf(ObdProtocol.j1850Pwm), '41.6 kbit/s');
      expect(busSpeedOf(ObdProtocol.j1850Vpw), '10.4 kbit/s');
      expect(busSpeedOf(ObdProtocol.iso9141), '10.4 kbaud');
      expect(busSpeedOf(ObdProtocol.kwp5baud), '10.4 kbaud');
      expect(busSpeedOf(ObdProtocol.kwpFast), '10.4 kbaud');
      expect(busSpeedOf(ObdProtocol.user1), 'set in the adapter');
      expect(busSpeedOf(ObdProtocol.user2), 'set in the adapter');
      expect(busSpeedOf(ObdProtocol.auto), isNull);
    });

    test('CAN ID size', () {
      expect(idSizeOf(ObdProtocol.can11_500), '11-bit');
      expect(idSizeOf(ObdProtocol.can29_500), '29-bit');
      expect(idSizeOf(ObdProtocol.j1939), '29-bit');
      expect(idSizeOf(ObdProtocol.iso9141), isNull);
      expect(idSizeOf(ObdProtocol.j1850Pwm), isNull);
    });

    test('elapsedText formats minutes and hours', () {
      expect(elapsedText(Duration.zero), '0:00');
      expect(elapsedText(const Duration(seconds: 42)), '0:42');
      expect(elapsedText(const Duration(minutes: 12, seconds: 5)), '12:05');
      expect(elapsedText(const Duration(hours: 1, minutes: 2, seconds: 5)), '1:02:05');
      expect(elapsedText(const Duration(milliseconds: -300)), '0:00');
    });
  });

  group('serial speed', () {
    test('lineBaud is the speed a serial adapter answered at', () async {
      final v = VehicleRepository();
      await v.connect(TransportSpec(
        'USB demo',
        () => SerialObdTransport(DemoSerialLink(adapterBaud: 38400, latency: const Duration(milliseconds: 1)), name: 'USB demo'),
      ));
      await _waitConnected(v);
      expect(v.lineBaud, 38400);
      await v.disconnect();
      expect(v.lineBaud, isNull);
    });

    test('no serial speed over the demo link', () async {
      final v = VehicleRepository();
      await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      await _waitConnected(v);
      expect(v.lineBaud, isNull);
      await v.disconnect();
    });
  });

  group('details content', () {
    test('connected demo car', () async {
      final v = VehicleRepository();
      await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      await _waitConnected(v);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final g = connectionDetails(v);
      expect([for (final x in g) x.title], ['Car bus', 'Adapter', 'Live', 'Car']);
      Map<String, String> rows(String title) => {for (final r in g.firstWhere((x) => x.title == title).rows) r.$1: r.$2};
      expect(rows('Car bus')['Protocol'], 'ISO 15765-4 (CAN 11/500)');
      expect(rows('Car bus')['IDs'], '11-bit');
      expect(rows('Car bus')['Bus speed'], '500 kbit/s');
      expect(rows('Adapter')['Adapter'], 'Demo car');
      expect(rows('Adapter')['Link'], 'Demo');
      expect(rows('Adapter')['Serial speed'], 'none (Demo link)');
      expect(rows('Adapter')['Chip'], startsWith('ELM327'));
      expect(rows('Live')['State'], 'Connected');
      expect(rows('Live')['Refresh'], endsWith(' Hz'));
      expect(rows('Live')['Sensors'], endsWith(' supported'));
      expect(rows('Live').containsKey('Recording'), isFalse);
      expect(rows('Car')['VIN'], DemoElm327.vin);
      await v.disconnect();
    });

    test('serial adapter shows its line speed', () async {
      final v = VehicleRepository();
      await v.connect(TransportSpec(
        'USB demo',
        () => SerialObdTransport(DemoSerialLink(adapterBaud: 38400, latency: const Duration(milliseconds: 1)), name: 'USB demo'),
      ));
      await _waitConnected(v);
      final adapter = connectionDetails(v).firstWhere((x) => x.title == 'Adapter');
      expect({for (final r in adapter.rows) r.$1: r.$2}['Serial speed'], '38400 baud');
      expect({for (final r in adapter.rows) r.$1: r.$2}['Link'], 'USB');
      await v.disconnect();
    });

    test('no adapter info yet: dashes, no throw', () {
      final v = VehicleRepository();
      final g = connectionDetails(v);
      final all = {for (final x in g) for (final r in x.rows) r.$1: r.$2};
      expect(all['Protocol'], '—');
      expect(all['Bus speed'], '—');
      expect(all['Chip'], '—');
      expect(all['VIN'], '—');
      expect(all['State'], 'Not connected');
    });
  });

  group('glow', () {
    test('strength 3 of 5: blur 5 to 13 px, spread 0 to 2 px, opacity 0.23 to 0.58', () {
      final lo = RecGlow.levelAt(0), hi = RecGlow.levelAt(1);
      expect(lo.$1, 5);
      expect(lo.$2, 0);
      expect(lo.$3, closeTo(0.23, 1e-9));
      expect(hi.$1, 13);
      expect(hi.$2, 2);
      expect(hi.$3, closeTo(0.58, 1e-9));
    });

    test('one slow pulse every 2 s', () {
      expect(RecGlow.phaseAt(Duration.zero), 0);
      expect(RecGlow.phaseAt(const Duration(milliseconds: 1000)), closeTo(1, 1e-9));
      expect(RecGlow.phaseAt(const Duration(milliseconds: 2000)), closeTo(0, 1e-9));
      expect(RecGlow.phaseAt(const Duration(milliseconds: 500)), closeTo(0.5, 1e-9));
      expect(RecGlow.phaseAt(const Duration(milliseconds: 3000)), closeTo(1, 1e-9));
    });

    testWidgets('redraws about 20 times a second, not every frame', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Center(child: RecGlow(on: true, color: Color(0xFFF87171), child: SizedBox(width: 60, height: 24))),
      ));
      double blur() => (tester.widget<DecoratedBox>(find.byKey(const ValueKey('rec-glow'))).decoration as ShapeDecoration)
          .shadows!
          .single
          .blurRadius;
      var changes = 0, frames = 0;
      var last = blur();
      // Sixty 60 Hz frames: a vsync-driven glow would change on every one.
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(microseconds: 16667));
        frames++;
        final b = blur();
        if (b != last) changes++;
        last = b;
      }
      expect(frames, 60);
      expect(changes, inInclusiveRange(1, RecGlow.fps + 1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('top bar', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('rev_header_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<(SettingsRepository, GarageRepository, VehicleRepository)> boot(WidgetTester tester, {bool reduceMotion = false, double width = 412}) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs);
      final care = CareRepository(prefs);
      final vehicle = VehicleRepository()
        ..drivesDir = (() async => '${tmp.path}/drives')
        ..csvDir = (() async => '${tmp.path}/csv');
      care.garage.attach(vehicle); // as main() does: connected cars join the garage
      await tester.binding.setSurfaceSize(Size(width, 900));
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(top: 30, bottom: 20);
      addTearDown(tester.view.reset);
      if (reduceMotion) {
        tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      }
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
      await tester.pump(const Duration(milliseconds: 300));
      return (settings, care.garage, vehicle);
    }

    Future<void> connectDemo(WidgetTester tester, VehicleRepository v) async {
      await tester.runAsync(() async {
        await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
        await _waitConnected(v);
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump(const Duration(milliseconds: 200));
    }

    Future<void> done(WidgetTester tester, VehicleRepository v) async {
      await tester.runAsync(() => v.disconnect());
      await tester.pump(const Duration(milliseconds: 500));
    }

    final panel = find.byKey(const ValueKey('details-panel'));
    final bar = find.byKey(const ValueKey('header-details'));

    testWidgets('nothing connected: tapping the bar opens Connect, no panel', (tester) async {
      await boot(tester);
      await tester.tap(bar);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ConnectSheet), findsOneWidget);
      expect(panel, findsNothing);
    });

    testWidgets('connected: tap opens the details, tap again closes them', (tester) async {
      final (_, _, v) = await boot(tester);
      await connectDemo(tester, v);
      expect(find.text('CAN 11/500'), findsOneWidget, reason: 'short protocol on the bar');
      expect(find.textContaining(RegExp(r'\d Hz$')), findsNothing, reason: 'Hz is off the bar on a phone');
      await tester.tap(bar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(panel, findsOneWidget);
      expect(find.byType(ConnectSheet), findsNothing);
      expect(tester.widget<Text>(find.byKey(const ValueKey('detail-Bus speed'))).data, '500 kbit/s');
      expect(tester.widget<Text>(find.byKey(const ValueKey('detail-Protocol'))).data, 'ISO 15765-4 (CAN 11/500)');
      expect(tester.widget<Text>(find.byKey(const ValueKey('detail-Refresh'))).data, endsWith(' Hz'));
      // The panel sits under the bar, over the page.
      expect(tester.getTopLeft(panel).dy, greaterThanOrEqualTo(tester.getBottomLeft(bar).dy));
      await tester.tap(bar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(panel, findsNothing);
      await done(tester, v);
    });

    testWidgets('tap outside, page change and disconnect all close the panel', (tester) async {
      // 600 px: the Vehicle page's action row overflows at 412 px in the
      // test font only (block glyphs are wider than real text).
      final (_, _, v) = await boot(tester, width: 600);
      await connectDemo(tester, v);
      await tester.tap(bar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(panel, findsOneWidget);
      await tester.tapAt(const Offset(206, 820));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(panel, findsNothing, reason: 'tap outside');

      await tester.tap(bar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(panel, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('details-car')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(panel, findsNothing, reason: 'page change');
      // Car details lands on the connected car's Details tab.
      expect(find.text('Refresh rate'), findsOneWidget);

      await tester.tap(bar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(panel, findsOneWidget);
      await tester.runAsync(() => v.disconnect());
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(panel, findsNothing, reason: 'disconnect');
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('studio header opens the panel too', (tester) async {
      final (settings, _, v) = await boot(tester);
      settings.setPreset(Presets.studio);
      await connectDemo(tester, v);
      await tester.tap(bar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(panel, findsOneWidget);
      await tester.tap(bar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await done(tester, v);
    });

    testWidgets('record pill: start, running time with a glow, stop', (tester) async {
      final (_, _, v) = await boot(tester);
      await connectDemo(tester, v);
      final label = find.byKey(const ValueKey('rec-label'));
      expect(tester.widget<Text>(label).data, 'Record');
      expect(find.byKey(const ValueKey('rec-glow')), findsNothing);
      await tester.runAsync(() => v.startLog([pidById[0x0C]!], const Units(UnitSystem.metric)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(v.logging, isTrue);
      expect(tester.widget<Text>(label).data, 'Stop · 0:00');
      expect(find.byKey(const ValueKey('rec-glow')), findsOneWidget);
      // The glow pulses: its shadow changes between frames.
      BoxShadow shadow() => (tester.widget<DecoratedBox>(find.byKey(const ValueKey('rec-glow'))).decoration as ShapeDecoration).shadows!.single;
      final a = shadow();
      await tester.pump(const Duration(milliseconds: 400));
      expect(shadow().blurRadius, isNot(a.blurRadius));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2100)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<Text>(label).data, 'Stop · 0:02');
      await tester.runAsync(() => v.stopLog());
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<Text>(label).data, 'Record');
      expect(find.byKey(const ValueKey('rec-glow')), findsNothing);
      await done(tester, v);
    });

    testWidgets('tapping Record starts a recording', (tester) async {
      final (_, _, v) = await boot(tester);
      await connectDemo(tester, v);
      await tester.tap(find.byKey(const ValueKey('rec-pill')));
      for (var i = 0; i < 100 && !v.logging; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(v.logging, isTrue);
      await tester.runAsync(() => v.stopLog());
      await tester.pump(const Duration(milliseconds: 300));
      await done(tester, v);
    });

    testWidgets('remove animations: the glow is steady', (tester) async {
      final (_, _, v) = await boot(tester, reduceMotion: true);
      await connectDemo(tester, v);
      await tester.runAsync(() => v.startLog([pidById[0x0C]!], const Units(UnitSystem.metric)));
      await tester.pump(const Duration(milliseconds: 300));
      BoxShadow shadow() => (tester.widget<DecoratedBox>(find.byKey(const ValueKey('rec-glow'))).decoration as ShapeDecoration).shadows!.single;
      final a = shadow();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(shadow().blurRadius, a.blurRadius);
      expect(a.blurRadius, RecGlow.levelAt(RecGlow.steady).$1);
      await tester.runAsync(() => v.stopLog());
      await done(tester, v);
    });
  });
}
