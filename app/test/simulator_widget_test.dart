import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/simulator_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/drives/drive_io.dart' show isDesktopPlatform;
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/connect/connection_stages_view.dart';
import 'package:revline/ui/features/simulator/simulator_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<(SettingsRepository, SimulatorRepository)> _boot(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final settings = SettingsRepository(prefs);
  final care = CareRepository(prefs);
  final sim = SimulatorRepository();
  final vehicle = VehicleRepository();
  addTearDown(() async {
    await tester.runAsync(sim.shutdown);
  });
  tester.view.physicalSize = const Size(1280, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: care),
      ChangeNotifierProvider.value(value: care.garage),
      ChangeNotifierProvider(create: (_) => LinkRepository()),
      ChangeNotifierProvider.value(value: sim),
      ChangeNotifierProvider.value(value: vehicle),
      ChangeNotifierProvider(create: (_) => PackRepository(prefs)),
    ],
    child: const RevlineApp(),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  return (settings, sim);
}

Future<void> _openSimulator(WidgetTester tester) async {
  await tester.tap(find.text('Simulator'));
  await tester.pump(const Duration(milliseconds: 250));
  expect(find.byKey(const ValueKey('sim-workspace-header')), findsOneWidget);
}

void main() {
  testWidgets('desktop sidebar opens CAN workspace and simulator', (tester) async {
    await _boot(tester);
    if (isDesktopPlatform) {
      await tester.tap(find.text('CAN workspace'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Adapter traffic'), findsOneWidget);
    }
    await _openSimulator(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native sidebar opens simulator; all 12 sections and live themes render', (tester) async {
    final (settings, sim) = await _boot(tester);
    await _openSimulator(tester);

    expect(find.byType(SimulatedConnectionBanner), findsWidgets);
    expect(find.text('SIMULATED / DEMO — NOT REAL VEHICLE HARDWARE'), findsWidgets);
    expect(find.textContaining('Synthetic workspace inside Revline desktop'), findsOneWidget);

    for (final s in SimulatorSection.values) {
      final nav = find.byKey(ValueKey('sim-nav-${s.name}'));
      await tester.ensureVisible(nav);
      await tester.tap(nav);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(ValueKey('sim-section-${s.name}')), findsOneWidget, reason: s.name);
      expect(tester.takeException(), isNull, reason: s.name);
    }

    for (final p in Presets.all) {
      settings.setPreset(p);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final ctx = tester.element(find.byType(SimulatorView));
      expect(Theme.of(ctx).extension<RevTokens>()!.id, p.id, reason: p.id);
      final title = tester.widget<Text>(find.text('Vehicle Simulator').first);
      expect(title.style?.color, p.text, reason: p.id);
      expect(tester.takeException(), isNull, reason: p.id);
    }
    await tester.runAsync(sim.shutdown);
  });

  testWidgets('session persists across navigation with shell status and stop control', (tester) async {
    final (_, sim) = await _boot(tester);
    await _openSimulator(tester);

    await tester.ensureVisible(find.byKey(const ValueKey('sim-start-session')));
    await tester.tap(find.byKey(const ValueKey('sim-start-session')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(sim.sessionActive, isTrue);
    expect(find.text('SESSION ACTIVE'), findsOneWidget);
    expect(find.byKey(const ValueKey('sim-active-bar')), findsOneWidget);

    // Navigate away to Live and back: the session and status strip survive.
    await tester.tap(find.text('Live').first);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('sim-active-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('sim-stop-global')), findsOneWidget);
    expect(find.textContaining('SIMULATED SESSION ACTIVE'), findsOneWidget);
    expect(sim.sessionActive, isTrue);

    await tester.tap(find.text('Simulator'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('sim-workspace-header')), findsOneWidget);
    expect(sim.sessionActive, isTrue);

    await tester.tap(find.byKey(const ValueKey('sim-stop-global')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(sim.sessionActive, isFalse);
    expect(find.byKey(const ValueKey('sim-active-bar')), findsNothing);
    await tester.runAsync(sim.shutdown);
  });

  testWidgets('connection tests render #30 eight-stage checklist, timestamped events and console', (tester) async {
    final (_, sim) = await _boot(tester);
    await _openSimulator(tester);

    final runButton = find.byKey(const ValueKey('sim-run-handshake'));
    await tester.ensureVisible(runButton);
    expect(tester.widget<FilledButton>(runButton).onPressed, isNotNull);
    final snap = await tester.runAsync(() => sim.runConnectionTest());
    await tester.pump(const Duration(milliseconds: 100));
    expect(snap, isNotNull);
    expect(sim.lastSnapshot, isNotNull);
    expect(sim.lastSnapshot!.isSimulated, isTrue);
    expect(sim.lastSnapshot!.passedCount, 8);

    final connNav = find.byKey(const ValueKey('sim-nav-connectionTests'));
    await tester.ensureVisible(connNav);
    await tester.tap(connNav);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(ConnectionStagesChecklist), findsOneWidget);
    expect(find.text('1. Discover diagnostic adapter'), findsOneWidget);
    expect(find.text('8. Vehicle connected — diagnostics ready'), findsOneWidget);
    expect(find.byKey(const ValueKey('sim-stage-events')), findsOneWidget);
    expect(find.byKey(const ValueKey('sim-connection-summary')), findsOneWidget);
    expect(find.byKey(const ValueKey('sim-conn-copy')), findsOneWidget);

    final consoleNav = find.byKey(const ValueKey('sim-nav-commandConsole'));
    await tester.ensureVisible(consoleNav);
    await tester.tap(consoleNav);
    await tester.pump(const Duration(milliseconds: 150));
    await Scrollable.ensureVisible(tester.element(find.byKey(const ValueKey('sim-console-send'))), alignment: 0.5);
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('sim-console-input')), 'ATI');
    await tester.tap(find.byKey(const ValueKey('sim-console-send')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('sim-console-last')), findsOneWidget);
    expect(find.textContaining('ELM327 v2.2 SIMULATOR'), findsWidgets);
    expect(find.byKey(const ValueKey('sim-console-trace')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(sim.shutdown);
  });

  testWidgets('network server UI shows loopback default, LAN warning and rejects WAN bind', (tester) async {
    final (_, sim) = await _boot(tester);
    await _openSimulator(tester);

    final netNav = find.byKey(const ValueKey('sim-nav-networkServer'));
    await tester.ensureVisible(netNav);
    await tester.tap(netNav);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Loopback only (127.0.0.1) — no LAN/WAN exposure.'), findsOneWidget);
    expect(find.byKey(const ValueKey('sim-lan-warning')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('sim-server-bind')), '192.168.1.20');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('sim-lan-warning')), findsOneWidget);
    expect(find.textContaining('LAN EXPOSURE WARNING'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byKey(const ValueKey('sim-server-bind')), '0.0.0.0');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('sim-bind-problem')), findsOneWidget);
    expect(find.textContaining('private LAN IPv4'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sim-server-start')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(sim.serverRunning, isFalse);
    expect(find.byKey(const ValueKey('sim-server-error')), findsOneWidget);
    await tester.runAsync(sim.shutdown);
  });

  testWidgets('test automation runs a synthetic scenario and exports results', (tester) async {
    final (_, sim) = await _boot(tester);
    await _openSimulator(tester);

    final autoNav = find.byKey(const ValueKey('sim-nav-testAutomation'));
    await tester.ensureVisible(autoNav);
    await tester.tap(autoNav);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('sim-scenario-json')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('sim-scenario-run')));
    await tester.tap(find.byKey(const ValueKey('sim-scenario-run')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(sim.lastRun, isNotNull);
    expect(sim.lastRun!.passed, isTrue);
    expect(find.byKey(const ValueKey('sim-run-results')), findsOneWidget);
    expect(find.byKey(const ValueKey('sim-run-summary')), findsOneWidget);
    expect(sim.exportResultsJson(), contains('"hardwareVerified": false'));
    expect(tester.takeException(), isNull);
    await tester.runAsync(sim.shutdown);
  });
}
