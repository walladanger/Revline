import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/frame_stats.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/widgets/glass_bars.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<SettingsRepository> boot(WidgetTester tester, {bool? glass}) async {
    SharedPreferences.setMockInitialValues({'glassBars': ?glass});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs);
    final care = CareRepository(prefs);
    final vehicle = VehicleRepository();
    await tester.binding.setSurfaceSize(const Size(412, 900));
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 30, bottom: 20);
    addTearDown(tester.view.reset);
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
    return settings;
  }

  testWidgets('on by default: page scrolls under blurred bars and starts below them', (tester) async {
    await boot(tester);
    // Care has no phone bar slot since 2026-12-13: More → Maintenance.
    await tester.tap(find.text('More').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Maintenance').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(EdgeBlur), findsNWidgets(2), reason: 'top and bottom bar');
    expect(find.byType(BackdropFilter), findsWidgets);

    // The page itself fills the screen, from the very top to the very bottom.
    final list = find.byType(ListView).first;
    expect(tester.getTopLeft(list).dy, 0);
    expect(tester.getBottomLeft(list).dy, 900);

    // At rest its first row sits below the header and the fade.
    final header = tester.getBottomLeft(find.text('Not connected').first).dy;
    final first = tester.getTopLeft(find.text('Odometer').first).dy;
    expect(first, greaterThan(header));

    // The navigation bar is see-through: the tint comes from the blur layer.
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(nav.backgroundColor, Colors.transparent);
  });

  testWidgets('turned off: solid bars, page between them', (tester) async {
    final settings = await boot(tester, glass: false);
    expect(settings.glassBars, isFalse);
    // Care has no phone bar slot since 2026-12-13: More → Maintenance.
    await tester.tap(find.text('More').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Maintenance').last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(EdgeBlur), findsNothing);
    final list = find.byType(ListView).first;
    expect(tester.getTopLeft(list).dy, greaterThan(30));
    expect(tester.getBottomLeft(list).dy, lessThan(900 - 66));
  });

  testWidgets('the switch in Settings flips it live', (tester) async {
    final settings = await boot(tester);
    expect(find.byType(EdgeBlur), findsWidgets);
    settings.setGlassBars(false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(EdgeBlur), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('glassBars'), isFalse);
  });

  testWidgets('underBars adds nothing outside the shell', (tester) async {
    late EdgeInsets got;
    await tester.pumpWidget(Builder(builder: (context) {
      got = underBars(context, const EdgeInsets.fromLTRB(16, 8, 16, 24));
      return const SizedBox();
    }));
    expect(got, const EdgeInsets.fromLTRB(16, 8, 16, 24));
  });

  test('frame meter: separate buckets for bars on and off, averages and slow frames', () {
    final fs = FrameStats.instance..reset();
    expect(fs.summary(glass: true), isNull);
    fs.glassOn = true;
    for (var i = 0; i < 100; i++) {
      fs.record(
        build: const Duration(microseconds: 2000),
        raster: Duration(microseconds: i < 90 ? 4000 : 30000),
        total: Duration(microseconds: i < 90 ? 7000 : 40000),
      );
    }
    fs.glassOn = false;
    for (var i = 0; i < 40; i++) {
      fs.record(build: const Duration(milliseconds: 2), raster: const Duration(milliseconds: 3), total: const Duration(milliseconds: 6));
    }
    final on = fs.summary(glass: true)!, off = fs.summary(glass: false)!;
    expect(on.frames, 100);
    expect(on.rasterMs, closeTo(6.6, 0.01)); // 90 × 4 ms + 10 × 30 ms
    expect(on.uiMs, closeTo(2.0, 0.01));
    expect(on.slowPercent, closeTo(10, 0.01), reason: '10 frames of 40 ms are over any budget; 7 ms is under 60 Hz');
    expect(off.frames, 40);
    expect(off.rasterMs, closeTo(3.0, 0.01));
    fs.reset();
    expect(fs.summary(glass: false), isNull);
  });
}
