import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/models/record_set.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/debuglog/debug_log_view.dart';
import 'package:revline/ui/features/logging/logging_view.dart';
import 'package:revline/ui/features/settings/settings_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'storage_test_fakes.dart';

/// PROD-040.18: Settings → Data logging & diagnostics, in the app's own look,
/// with the Debug log page folded in.

void main() {
  late SharedPreferences prefs;
  late SettingsRepository settings;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsRepository(prefs);
  });

  Future<void> pump(WidgetTester tester, Widget home, {Size size = const Size(412, 1400)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final log = FakeLog(fileList: const [], path: null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: PackRepository(prefs)),
        ChangeNotifierProvider.value(value: CareRepository(prefs, imperial: false)),
        ChangeNotifierProvider.value(value: VehicleRepository()),
        ChangeNotifierProvider<DataFolder>.value(value: FakeFolder(prefs, chosen: true)),
        ChangeNotifierProvider<DebugLog>.value(value: log),
      ],
      child: MaterialApp(theme: Presets.studioNight.toTheme(), home: home),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, int i) async {
    await tester.tap(find.byKey(ValueKey('logging:tab:$i')));
    await tester.pumpAndSettle();
  }

  testWidgets('four pill tabs; no Material tab bar, no radio list', (tester) async {
    await pump(tester, const LoggingView());
    for (final label in ['Recording', 'Quality', 'Benchmark', 'Debug log']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    for (var i = 0; i < 4; i++) {
      await tab(tester, i);
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(RadioListTile<Object>), findsNothing);
      expect(find.byWidgetPredicate((w) => w is RadioListTile), findsNothing);
    }
  });

  testWidgets('openDebugLog lands on the Debug log tab', (tester) async {
    await pump(tester, Builder(builder: (context) => TextButton(onPressed: () => openDebugLog(context), child: const Text('go'))));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.byType(LoggingView), findsOneWidget);
    expect(find.byKey(const ValueKey('debug:level:verbose')), findsOneWidget);
  });

  testWidgets('Recording: default set, auto-stop and system data change the same settings', (tester) async {
    await pump(tester, const LoggingView());
    await tester.tap(find.byKey(const ValueKey('rec:default:fast')));
    await tester.pumpAndSettle();
    expect(settings.recordDefault, RecordSet.fast);
    expect(settings.autoStopRecording, isTrue);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('rec:autoStop')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rec:autoStop')));
    await tester.pumpAndSettle();
    expect(settings.autoStopRecording, isFalse);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('rec:system')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rec:system')));
    await tester.pumpAndSettle();
    expect(settings.includeSystemData, isTrue);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('rec:slow:6')), -200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rec:slow:6')));
    await tester.pumpAndSettle();
    expect(settings.slowPerCycle, 6);
  });

  testWidgets('Recording: pick the saved set', (tester) async {
    await pump(tester, const LoggingView());
    await tester.tap(find.byKey(const ValueKey('rec:pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick:0C')));
    await tester.tap(find.byKey(const ValueKey('pick:10')));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(settings.savedPids, [0x0C, 0x10]);
  });

  testWidgets('Quality: stale-after, green badge and the pop-up switch persist', (tester) async {
    await pump(tester, const LoggingView(initialTab: 1));
    await tester.tap(find.byKey(const ValueKey('q:stale:5')));
    await tester.tap(find.byKey(const ValueKey('q:green:95')));
    await tester.tap(find.byKey(const ValueKey('q:popup')));
    await tester.pumpAndSettle();
    final again = SettingsRepository(prefs);
    expect(again.staleAfterSec, 5);
    expect(again.greenPct, 95);
    expect(again.qualityPopup, isFalse);
  });

  testWidgets('Benchmark: Run is off until an adapter is connected', (tester) async {
    await pump(tester, const LoggingView(initialTab: 2));
    final run = tester.widget<FilledButton>(find.byKey(const ValueKey('bench:run')));
    expect(run.onPressed, isNull);
    expect(find.textContaining('Connect an adapter'), findsOneWidget);
  });

  testWidgets('Settings: auto-stop moved out of Behaviour', (tester) async {
    await pump(tester, const Scaffold(body: SettingsView()));
    expect(find.text('Stop recording when the engine is off'), findsNothing);
  });

  testWidgets('Recording: the extras', (tester) async {
    await pump(tester, const LoggingView());
    for (final k in ['rec:stopAfter:5', 'rec:autoStart', 'rec:readAtStart', 'rec:markers']) {
      await tester.scrollUntilVisible(find.byKey(ValueKey(k)), 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(k)));
      await tester.pumpAndSettle();
    }
    expect(settings.stopAfterMin, 5);
    expect(settings.startWhenMoving, isTrue);
    expect(settings.readAtStart, isTrue);
    expect(settings.markers, isTrue);
  });
}
