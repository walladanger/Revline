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
import 'package:revline/ui/features/drives/quality_badge.dart';
import 'package:revline/ui/features/drives/share_drive.dart';
import 'package:revline/ui/features/record/quality_popup.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'drive_fixtures.dart';

/// PROD-040.18: the quality pop-up, drive badges, the System tab and the
/// warning before sharing a System data drive.

QualitySummary q(double fresh) => QualitySummary(fresh: fresh, lowSpells: 0, lowSeconds: 0);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  group('badge level', () {
    test('green from greenPct, amber from 80, red below', () {
      expect(badgeLevel(q(.95), 90), BadgeLevel.green);
      expect(badgeLevel(q(.92), 90), BadgeLevel.green);
      expect(badgeLevel(q(.92), 95), BadgeLevel.amber);
      expect(badgeLevel(q(.85), 90), BadgeLevel.amber);
      expect(badgeLevel(q(.70), 90), BadgeLevel.red);
      expect(badgeLevel(null, 90), isNull);
    });
    test('badge text', () => expect(badgeText(q(.923)), '92 % fresh'));
  });

  group('warning once per spell', () {
    test('mute lasts for the recording it was set in', () {
      final w = QualityWarnings();
      final rec1 = DateTime(2026, 12, 12, 9);
      expect(w.shouldShow(popupOn: true, recordingStart: rec1), isTrue);
      w.mute(rec1);
      expect(w.shouldShow(popupOn: true, recordingStart: rec1), isFalse);
      expect(w.shouldShow(popupOn: true, recordingStart: DateTime(2026, 12, 12, 10)), isTrue);
    });
    test('the setting off shows nothing', () {
      expect(QualityWarnings().shouldShow(popupOn: false, recordingStart: DateTime(2026)), isFalse);
    });
  });

  Widget host(Widget child) => MaterialApp(theme: Presets.studioNight.toTheme(), home: Scaffold(body: child));

  testWidgets('the pop-up names the problem and offers three buttons', (tester) async {
    var stopped = 0, opened = 0, muted = 0;
    await tester.pumpWidget(host(Builder(
      builder: (context) => TextButton(
        onPressed: () => showQualityPopup(
          context,
          const QualityLow(12, 3, 10, 4),
          const ['MAF', 'Fuel trim'],
          onStop: () => stopped++,
          onSettings: () => opened++,
          onMute: () => muted++,
        ),
        child: const Text('go'),
      ),
    )));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 of 10 sensors stale'), findsOneWidget);
    expect(find.textContaining('MAF'), findsOneWidget);
    expect(find.text('Keep recording'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    expect(find.text('Open settings'), findsOneWidget);
    await tester.tap(find.text("Don't warn again this recording"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep recording'));
    await tester.pumpAndSettle();
    expect(muted, 1);
    expect(stopped + opened, 0);
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(stopped, 1);
  });

  testWidgets('sharing a System data drive warns first; others share straight away', (tester) async {
    final shared = <String>[];
    await tester.pumpWidget(host(Builder(
      builder: (context) => Column(children: [
        TextButton(onPressed: () => shareDrive(context, '/a.revline', system: true, share: shared.add), child: const Text('sys')),
        TextButton(onPressed: () => shareDrive(context, '/b.revline', system: false, share: shared.add), child: const Text('plain')),
      ]),
    )));
    await tester.tap(find.text('plain'));
    await tester.pumpAndSettle();
    expect(shared, ['/b.revline']);
    await tester.tap(find.text('sys'));
    await tester.pumpAndSettle();
    expect(find.textContaining('raw adapter traffic and your VIN'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(shared, ['/b.revline']);
    await tester.tap(find.text('sys'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(shared, ['/b.revline', '/a.revline']);
  });

  group('drives', () {
    late Directory tmp;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('revline_quality_ui');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<DriveLibrary> pumpDrives(WidgetTester tester) async {
      final made = await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final lib = DriveLibrary(prefs);
        final dir = Directory(await lib.dir())..createSync(recursive: true);
        writeFixture(dir, 'revline_20261212_090000.revline', qualityDrive(system: true));
        writeFixture(dir, 'revline_20261127_081004.revline', syntheticDrive(minutes: 2));
        await lib.refresh();
        return (lib, SettingsRepository(prefs));
      });
      final (lib, settings) = made!;
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(MultiProvider(
        providers: [ChangeNotifierProvider.value(value: settings), ChangeNotifierProvider.value(value: lib)],
        child: MaterialApp(theme: Presets.studioNight.toTheme(), home: const Scaffold(body: DrivesView())),
      ));
      await settle(tester);
      return lib;
    }

    testWidgets('the list badges format-2 drives only; the viewer has a System tab for System drives', (tester) async {
      await pumpDrives(tester);
      expect(find.byType(QualityBadge), findsOneWidget, reason: 'the older drive has no summary');
      expect(find.text('92 % fresh'), findsOneWidget);
      await tester.tap(find.textContaining('12 Dec 2026'));
      await settle(tester);
      expect(find.text('System'), findsOneWidget);
      await tester.tap(find.text('System'));
      await settle(tester);
      expect(find.text('010C'), findsWidgets);
      expect(find.textContaining('4.0 Hz'), findsOneWidget);
      await tester.tap(find.text('010C').first);
      await settle(tester);
      expect(find.text('Chart'), findsOneWidget);

      await tester.tap(find.textContaining('27 Nov 2026'));
      await settle(tester);
      expect(find.text('System'), findsNothing);
    });
  });
}
