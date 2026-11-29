import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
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
    await tester.tap(find.text('Care').last);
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
    await tester.tap(find.text('Care').last);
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
}
